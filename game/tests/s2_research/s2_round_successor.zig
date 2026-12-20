//! A first ordinary nonterminal list's portable SEC read and next round.
//! No wall-clock/optical-latency approximation or synthetic controller.
const form = @import("s2_ordinary_formations");
const wire = form.second_pilot;
const std = @import("std");
pub const Menu = @import("s2_second_menu.zig").Menu;
/// Existing normalized program data and a real, current PORT texture backing;
/// initially empty is an explicit portable choice, not a retail VRAM snapshot.
pub const MenuInput = struct {
    sheet: *const wire.sheet.Ready,
    backing: *wire.sheet.Backing,
    flow_flags: u16, // actual work+8988, including the observed ready bit 0x20.
};
pub const Control = struct {
    visit: u64, // independent of this battle attempt generation
    // Source-observed values from the current fight, never inferred from
    // missing saved data. D4544 resets +2, but NOT prior +4 or +27.
    io_request: u8,
    io_program: u8,
    // Actual native fixed-width signed durations +2584,+2585,+2590.
    // The fourth, +2587, already has an owner in Actions.context.
    durations: [3]i8,
    bag: *wire.Bag,
};
const Read = struct { lba: u32, bytes: u32, destination: u32, completed: bool = false };
pub const Next = struct {
    lease: wire.Lease,
    saved: Control,
    selector: u8,
    asset: enum { submit, await_read, init, available } = .submit,
    read: ?Read = null,
    resource: ?wire.Resource = null,
    submitted: ?u32 = null,
    loaded: ?u32 = null,
    initialized: ?u32 = null,
    selected: ?u32 = null,
    fresh_commands: ?u32 = null,
    prepared: ?u32 = null,
    armed: ?u32 = null,
    freed: ?u32 = null,
    freed_nodes: u8 = 0,
    freed_effects: u8 = 0,
    round: u8 = 1,
    presentation: ?MenuInput = null,
    menu: ?Menu = null,
    sheet_session: wire.sheet.Session = .{},
    sheet_receipt: ?wire.sheet.Installed = null,
    status_phase: enum { dormant, prepare, transfer, expanding, open, closing, released } = .dormant,
    progress: u8 = 0,
    status_prepared: ?u32 = null,
    status_installed: ?u32 = null,
    status_close: ?u32 = null,
    status_released: ?u32 = null,
    menu_returned: ?u32 = null,
    turn_prepared: ?u32 = null,
    numbers: ?struct { frame: u32, before: usize, after: usize, len: u8, hold: ?anyerror } = null,
    phase: enum { playback, select, wait_pilot, start_pilot, await_flag, needs_menu_and_sheet, menu_input, prepare_commands, issue_commands, numerical_end } = .playback,
    nested: enum { inactive, actor_gate, recompute, command_gate, status_material } = .inactive,
    before: [6]u8 = @splat(0),
    after: [6]u8 = @splat(0),
    // C138 clears each compact row +80..84, including the enemy rows.
    pending: [12]?Pending = @splat(null),
    const Pending = struct { command: u8 = 255, modifier: u8 = 0, target: u8 = 255, option: u8 = 0, flags: u8 = 0 };

    fn check(n: *const Next, q: anytype) !void {
        if (n.lease.owner != @as(*const anyopaque, @ptrCast(q)) or n.lease.generation != q.generation or
            q.source.anchor != q.source or q.source.playback_owner != n.lease.owner or n.lease.issue != 1 or
            q.continuation == null or &q.continuation.? != n or n.lease.visit != n.saved.visit)
            return error.StaleS2SecondPilot;
    }
    pub fn issue(q: anytype, in: Control) !Next {
        if (in.visit == 0 or q.anchor != q or q.generation == 0 or q.stage != .scan or q.next != 0 or q.delay != 20 or q.source.phase != .list_exhausted or
            try q.source.disposition() != .next_commands or q.source.flags & 0x01000000 != 0) return error.UnboundS2RoundDisposition;
        // An occupied predecessor may owe a real header[8] finalizer. This
        // first program only admits the independently observed vacant prior.
        if (in.io_request != 0 or in.io_program != 0) return error.UnboundS2PriorOverlay;
        if (q.source.context.party_defense_turns == null) return error.UnboundS2RoundDurations;
        try in.bag.validate();
        return .{ .selector = (try q.source.disposition()).queuedProgram().?, .lease = .{ .owner = q, .visit = in.visit, .generation = q.generation, .issue = 1 }, .saved = in };
    }
    /// BBE74/BBD5C pump the actual existing native overlay queue. With
    /// D4544's state=2, current=0 and the first genuine 109 in the FIFO,
    /// D4720 submits THIS entry directly; D46A8 seek is for a subsequent
    /// entry, not an obligatory extra frame for the first one.
    pub fn poll(n: *Next, q: anytype, frame: u32) !void {
        try n.check(q);
        if (q.pass != .resource or frame != q.ordinal + 1) return error.StaleS2SecondPilot;
        const p = if (q.source.b.continuation) |*packet| packet else return;
        switch (n.asset) {
            .submit => {
                try p.validate();
                if (p.selector != n.selector) return error.WrongS2SecondPilotRead;
                n.read = .{ .lba = p.lba, .bytes = p.bytes, .destination = p.destination };
                n.submitted = frame;
                n.asset = .await_read;
            },
            .await_read => {
                if (frame <= n.submitted.?) return error.StaleS2SecondPilot;
                n.resource = try p.forRead(n.selector, &n.read.?, n.lease);
                n.loaded = frame;
                n.asset = .init; // D476C: actual return exposes header on next poll
            },
            .init => {
                if (frame <= n.loaded.? or !n.resource.?.isFor(p, &n.read.?, n.lease)) return error.StaleS2SecondPilot;
                n.read.?.completed = true;
                n.initialized = frame;
                n.asset = .available;
            },
            .available => {},
        }
    }
    pub fn ready(n: *const Next, q: anytype) !bool {
        try n.check(q);
        if (n.asset != .available) return false;
        const p = if (q.source.b.continuation) |*s| s else return error.UnboundS2SecondPilot;
        const r = n.resource orelse return error.StaleS2SecondPilot;
        try p.validate();
        if (p != r.packet or n.read == null or !r.isCompletedFor(&n.read.?, n.lease) or
            p.destination + p.pilot_offset != 0x8002c138) return error.StaleS2SecondPilot;
        return true;
    }
    /// Register only after the same SEC read, real second-round recompute and
    /// +0x20 observation. Missing/occupied backing is not an open window.
    pub fn attachMenu(n: *Next, q: anytype, in: MenuInput) !void {
        try n.check(q);
        if (q.pass != .outside or q.stage != .successor or n.phase != .needs_menu_and_sheet or n.armed != q.ordinal or
            n.presentation != null or n.round != 2 or q.source.flags != 0 or !try n.ready(q)) return error.StaleS2SecondCommands;
        if (in.flow_flags != 0x20) return error.UnboundS2SecondFlow; // don't erase a live return/terminal override
        const packet = n.resource.?.packet;
        const sh = if (packet.status_sheet) |*v| v else return error.UnboundS2StatusSheet;
        if (packet.command_rules == null or sh != in.sheet.manifest) return error.UnboundS2SecondMenu;
        try packet.command_rules.?.validate();
        _ = try wire.sheet.Ready.open(sh, in.sheet.bytes);
        if (in.backing.owner != n.lease.owner or in.backing.visit != n.lease.visit or in.backing.generation != n.lease.generation or
            in.backing.claim != null or in.backing.last_issue >= n.lease.issue) return error.StaleS2StatusSheet;
        const pages = in.backing.occupied_pages orelse return error.UnboundS2StatusBacking;
        const cluts = in.backing.occupied_cluts orelse return error.UnboundS2StatusBacking;
        if (in.backing.surface == null) return error.UnboundS2StatusBacking;
        if (pages[2] & 0x3000 != 0) return error.OccupiedS2StatusPages;
        var free: u16 = 0;
        for (cluts) |busy| free += @popCount(~busy);
        if (free < 2) return error.NoS2StatusClutSpace;
        n.presentation = in;
        n.status_phase = .prepare;
    }
    fn statusTick(n: *Next, q: anytype, frame: u32) !void {
        const p = n.presentation orelse return error.UnboundS2SecondRoundPresentation;
        const r = n.resource orelse return error.StaleS2SecondPilot;
        const read = if (n.read) |*x| x else return error.StaleS2SecondPilot;
        switch (n.status_phase) {
            .prepare => {
                // 4BF18/4AD9C: each compact has a header; these five current
                // statuses require an actual bound icon/actor render callback.
                for (q.view.rows) |row| if (row.status & 0x9064 != 0) return error.UnboundS2StatusIcon;
                try n.sheet_session.prepareSecondStatus(p.backing, p.sheet, r, read, n.lease);
                n.status_prepared = frame;
                n.status_phase = .transfer;
            },
            .transfer => {
                n.sheet_receipt = try n.sheet_session.installSecondStatus(r, read, n.lease);
                n.status_installed = frame;
                n.status_phase = .expanding;
            },
            .expanding, .closing => {
                // SEC 4C06C increments +152 once per actual graphics work
                // callback. 4C190 must release the received original section.
                n.progress += 1;
                if (n.progress == 17) {
                    if (n.status_phase == .closing) {
                        try n.sheet_session.releaseSecondStatus(n.sheet_receipt.?, r, read, n.lease);
                        n.status_phase = .released;
                        n.status_released = frame;
                        n.nested = .inactive;
                    } else n.status_phase = .open;
                    n.progress = 0;
                }
            },
            .open => {},
            .released, .dormant => return error.StaleS2SecondCommands,
        }
    }
    pub fn main(n: *Next, q: anytype, frame: u32) !void {
        try n.check(q);
        if (q.pass != .main or frame != q.ordinal + 1 or n.freed == null or frame <= n.freed.?) return error.StaleS2SecondPilot;
        switch (n.phase) {
            .select, .wait_pilot => {
                const poll_before = n.phase == .wait_pilot;
                if (!poll_before) q.view.camera.?.flags = 0; // BBCFC
                if (try n.ready(q)) {
                    n.selected = frame;
                    n.phase = .start_pilot;
                } else n.phase = .wait_pilot;
            },
            .start_pilot => {
                if (!try n.ready(q) or q.source.phase != .disposed or q.source.count != 0 or n.round != 1) return error.StaleS2SecondPilot;
                // C15C sorts the actual shared inventory again. Neither a
                // fresh bag nor already-sorted seed data is substituted.
                try n.saved.bag.sortForBattle();
                q.view.may_advance_record = false; // C174 clears +8560, not the earlier node disposal
                q.source.choices = @splat(null);
                for (n.pending[0 .. @as(usize, q.n) + q.m]) |*p| p.* = .{};
                q.source.phase = .awaiting_commands;
                n.fresh_commands = frame;
                n.phase = .await_flag;
                n.nested = .actor_gate;
            },
            .await_flag => {}, // C8D8 retains main until the nested flag is set.
            .needs_menu_and_sheet => {
                if (n.presentation == null or !try n.ready(q) or n.nested != .status_material or n.armed != q.ordinal or q.pad == null) return error.UnboundS2SecondRoundPresentation;
                const rules = if (n.resource.?.packet.command_rules) |*s| s else return error.UnboundS2SecondMenu;
                const sheet = if (n.resource.?.packet.status_sheet) |*s| s else return error.UnboundS2StatusSheet;
                if (sheet != n.presentation.?.sheet.manifest) return error.StaleS2StatusSheet;
                // Construct before changing the working rows; invalid input
                // cannot partially install a command buffer or spend a draw.
                const menu = try Menu.startAt(q.source, rules, n.saved.bag, frame, q.pad.?);
                try q.source.refreshMenuCombatants();
                // C8D8 consumes the proven flag, and *installs* CB30. CBE8
                // gets its own subsequent invocation; no confirm edge here.
                n.menu = menu;
                n.phase = .menu_input;
            },
            .menu_input => {
                const ui = if (n.menu) |*m| m else return error.StaleS2SecondCommands;
                if (ui.needsStatusClose() and n.status_phase == .open) { // FA18 sub1, separate from all ten window flags
                    n.status_phase = .closing;
                    n.status_close = frame;
                }
                try ui.tick(q.source, frame, q.pad orelse return error.MissingS2SecondInput, n.status_phase == .released);
                for (0..q.n) |i| {
                    const pend = if (n.pending[i]) |*x| x else return error.StaleS2SecondCommands;
                    pend.command = ui.raw_commands[i] orelse 255;
                    pend.target = ui.targets[i] orelse 255;
                }
                if (ui.phase == .prepared) {
                    if (n.status_released == null or frame <= n.status_released.?) return error.StaleS2SecondCommands;
                    n.menu_returned = frame;
                    n.phase = .prepare_commands;
                }
            },
            .prepare_commands => {
                try q.source.prepareSubmitted(q);
                n.turn_prepared = frame;
                n.phase = .issue_commands;
            },
            .issue_commands => {
                try q.source.beginSubmittedList(q);
                const start = q.draws.cursor;
                // SEC 3F284 loops IN the callback. Unsupported decisions
                // stop at their exact numerical boundary, never interpolate
                // extra actor/idle draws between two list nodes.
                var blocked: ?anyerror = null;
                numerical: while (true) {
                    switch (q.source.phase) {
                        .acting, .checked_knockout, .observer_recorded => {
                            _ = q.source.step(try q.source.ticket(), q.draws) catch |err| {
                                blocked = err;
                                break :numerical;
                            } orelse break;
                        },
                        .require_knockout_observer => {
                            const r = q.source.records()[q.source.count - 1].contact;
                            _ = q.source.observeKnockout(r, q.draws) catch |err| {
                                blocked = err;
                                break :numerical;
                            };
                        },
                        .require_observer_effect => {
                            const r = q.source.records()[q.source.count - 1].contact;
                            _ = q.source.applyObserverEffect(r, q.draws) catch |err| {
                                blocked = err;
                                break :numerical;
                            };
                        },
                        .no_living_enemies, .list_exhausted => break,
                        else => return error.StaleS2SecondCommands,
                    }
                }
                n.numbers = .{ .frame = frame, .before = start, .after = q.draws.cursor, .len = q.source.count, .hold = blocked };
                // An unbound candidate rolled itself back; all earlier
                // accepted rows remain. Don't expose further tickets or
                // claim this original main callback returned to the host.
                if (blocked != null) q.source.phase = .held_second_issuer;
                n.phase = .numerical_end;
            },
            .numerical_end => return error.UnboundS2SecondListPlayback,
            else => return error.StaleS2SecondPilot,
        }
    }
    fn allClear(q: anytype) bool {
        for (q.view.rows, q.runtime.actors) |r, a| if (r.flags & 1 != 0 and a.highlights != 0) return false;
        return true;
    }
    /// C513C→C5498→CA650: invoke exactly ONE current graphics-work +48
    /// callback, after main and sprite posing, before number/particle pools.
    pub fn afterSprites(n: *Next, q: anytype, frame: u32) !void {
        try n.check(q);
        if (q.pass != .after_sprites or frame != q.ordinal + 1) return error.StaleS2SecondPilot;
        if (n.nested == .inactive) return;
        if (!try n.ready(q) or n.freed == null) return error.StaleS2SecondPilot;
        switch (n.nested) {
            .actor_gate => if (allClear(q)) {
                n.nested = .recompute;
            }, // CA720→4B4CC installs 4B514
            .recompute => {
                if (n.round != 1 or n.prepared != null) return error.StaleS2SecondPilot;
                const d = q.source.context.party_defense_turns orelse return error.UnboundS2RoundDurations;
                const before = q.source.meters;
                try q.source.secondVitals(n.resource.?, &n.read.?, n.lease);
                n.before = before;
                n.round +%= 1;
                for (&n.saved.durations) |*v| if (v.* > 0) {
                    v.* -= 1;
                };
                if (d > 0) q.source.context.party_defense_turns = d - 1;
                n.after = q.source.meters;
                for (q.view.rows, 0..) |*r, i| r.status = if (i < q.n) q.source.people[i].defender.actor.status else q.source.enemies[i - q.n].status;
                n.prepared = frame;
                n.nested = .command_gate;
            },
            .command_gate => if (allClear(q)) {
                if (try q.source.disposition() != .next_commands) return error.UnboundS2RoundDisposition;
                // 4BE94 sets command flag 0x20 and 4BEF8 installs 4BF18.
                // Do NOT accept actual input or claim a status-page upload.
                n.armed = frame;
                n.nested = .status_material;
                n.phase = .needs_menu_and_sheet;
            },
            .status_material => try n.statusTick(q, frame),
            .inactive => unreachable,
        }
    }
};
