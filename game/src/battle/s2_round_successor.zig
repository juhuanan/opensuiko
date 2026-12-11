//! A first ordinary nonterminal list's portable SEC read and next round.
//! No wall-clock/optical-latency approximation or synthetic controller.
const form = @import("s2_ordinary_formations");
const wire = form.second_pilot;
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
    phase: enum { playback, select, wait_pilot, start_pilot, await_flag, needs_menu_and_sheet } = .playback,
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
    fn ready(n: *const Next, q: anytype) !bool {
        try n.check(q);
        if (n.asset != .available) return false;
        const p = if (q.source.b.continuation) |*s| s else return error.UnboundS2SecondPilot;
        const r = n.resource orelse return error.StaleS2SecondPilot;
        try p.validate();
        if (p != r.packet or n.read == null or !r.isCompletedFor(&n.read.?, n.lease) or
            p.destination + p.pilot_offset != 0x8002c138) return error.StaleS2SecondPilot;
        return true;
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
            .status_material => return error.UnboundS2SecondRoundPresentation,
            .inactive => unreachable,
        }
    }
};
