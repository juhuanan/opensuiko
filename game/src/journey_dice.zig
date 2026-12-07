//! Journey ownership of the source fixed-game request and its atomic return.
const std = @import("std");
const events = @import("field_events");
const pause = @import("pause_menu");
pub const games = @import("hq").optional_games;
pub const visual = @import("dice_presentation");
pub const Entry = @import("dice/dice_entry.zig");
pub const Result = @import("dice/dice_result.zig");

const Before = struct {
    money: u32,
    random: std.Random.DefaultPrng,
    save_counter: u32,
    flags: games.settle.DiceFlags,
};

pub const Hud = struct { wager: u32, balance: u32 };

pub const Active = struct {
    receipt: events.Receipt,
    entry: Entry = .{},
    dialogue: Entry.Dialogue = .{},
    result: ?Result = null,
    rolling_side: ?games.contracts.DiceSide = null,
    entry_audio_ready: bool = false,
    pending_exit: bool = false,
    exit_ready: bool = false,
    before: Before,
    payout: ?games.contracts.DicePayout = null,
    poses: [3]visual.Pose,
    frame: ?visual.Frame = null,
    animation: ?visual.Animation = null,
    aim_started: bool = false,
    hud: ?Hud = null,
    cursor: ?visual.Cursor = null,
    plain_wait: u8 = 0,
    plain_message: []const u8 = "",
};
pub const AudioEvents = struct {
    landings: u2 = 0,
    box_opened: bool = false,
    won: bool = false,
};

pub const MusicRequest = enum { entry, exit, restore_area_b };

pub fn pendingMusic(state: anytype) ?MusicRequest {
    const active = state.dice_game orelse return null;
    if (!usesModel(state)) return null;
    if (!active.entry_audio_ready) return .entry;
    if (active.pending_exit) return if (active.exit_ready) .restore_area_b else .exit;
    return null;
}

pub fn advanceFrame(state: anytype, menu_input: pause.Input, controls: Entry.Controls, music_ready: ?MusicRequest) !AudioEvents {
    const previous = try validateOwner(state);
    const model = if (usesModel(state)) state.dice_model else null;
    const request = pendingMusic(state);
    if (music_ready != null and music_ready != request) return error.UnexpectedDiceMusicAcknowledgment;
    if (request != null and music_ready == null) {
        state.elapsed_ticks +|= 1;
        return .{};
    }
    var active = previous;
    var next = state.dice_host.?.*;
    const action = try advanceRound(state, &active, &next, model, menu_input, controls);
    if (action != .play and next.session.?.dice.phase == .proposal) {
        if (model != null) {
            const payout = active.payout orelse return error.PendingDicePayout;
            const result = try next.session.?.dice.propose();
            if (!payout.complete or payout.balance != result.after_balance) return error.PendingDicePayout;
        }
        _ = try next.settleMode();
    }

    var cues: AudioEvents = .{};
    if (action == .finish) {
        try finish(state, active.receipt, &next);
    } else {
        if (model != null) {
            if (previous.animation != null) {
                for (active.frame.?.landed) |landed| cues.landings += @intFromBool(landed);
            }
            cues.box_opened = previous.dialogue.phase == .allocate and active.dialogue.phase == .opening;
            if (previous.result) |report| {
                const advanced = if (active.result) |result| result.cursor != report.cursor else true;
                const session = next.session.?.dice;
                cues.won = report.hand_report and report.cursor == 0 and advanced and
                    session.phase == .proposal and session.decision.?.outcome == .win;
            }
        }
        state.dice_host.?.* = next;
        state.dice_game = active;
    }
    state.elapsed_ticks +|= 1;
    return cues;
}

pub fn usesModel(state: anytype) bool {
    return state.dice_model != null and state.dice_host.?.session.?.dice.entry.variant == .fixed;
}

fn facts(state: anytype) !Before {
    const story = state.combat.progress.story.scenario orelse return error.MissingSourceStoryState;
    return .{
        .money = state.combat.progress.money,
        .random = state.combat.random,
        .save_counter = story.save_counter,
        .flags = .{ .fixed_won = story.scenario[12] & 1 != 0, .profit_goal = story.scenario[194] & 2 != 0 },
    };
}

fn validateField(state: anytype) !void {
    const owner = state.field_event orelse return error.MissingFieldDiceRequest;
    if (!std.mem.eql(u8, owner.binding.room, state.package.rooms[state.field_state.room].id) or
        owner.session.hero.x != state.field_state.x or owner.session.hero.y != state.field_state.y) return error.ScriptedDiceFieldMismatch;
    try owner.session.validate(owner.binding.*);
}

pub fn begin(state: anytype) !void {
    if (state.mode != .field or state.dice_game != null or state.menu.phase != .closed) return error.GameBusy;
    const owner = state.field_event orelse return error.MissingFieldDiceRequest;
    const receipt = owner.session.queuedFixedDice(owner.binding.*) orelse return error.MissingFieldDiceRequest;
    const host = state.dice_host orelse return error.MissingJourneyDiceHost;
    const packet = state.dice_model;
    if (packet) |model| try model.validate();
    if (host.ownsFrame()) return error.ModeAlreadyOwned;
    try validateField(state);
    const before = try facts(state);
    const family = try host.ledger.requireFamily(.dice);
    const source = owner.binding.population.source;
    const program = owner.binding.content.program(receipt.program) orelse return error.UnknownEventProgram;
    const digest = try games.types.parseHex32(source.sha256);
    if (!std.mem.eql(u8, source.file, family.overlay.path) or source.lba != family.overlay.lba or
        source.size != family.overlay.size or !std.mem.eql(u8, &digest, &family.overlay.sha256)) return error.UnknownCaller;
    const caller = for (family.callers) |entry| {
        if (source.room == entry.room and program.entity == entry.entity) break entry;
    } else return error.UnknownCaller;
    const variant: games.contracts.DiceVariant = @fromBackingInt(@intCast(caller.dice_variant orelse return error.UnknownDiceVariant));
    var next = host.*;
    next.wallet = .{ .money = before.money, .save_counter = before.save_counter, .dice_flags = before.flags };
    // shortcut: use Journey's native RNG until campaign BIOS stream ownership is bound.
    next.draws = .{ .prng = before.random };
    const identity = std.hash.Wyhash.hash(0, receipt.content_sha256);
    next.admit(.{
        .game = .dice,
        .caller_site = caller.site,
        .revision = next.wallet.revision,
        .entry = .{ .dice = .{
            .entry_id = receipt.instance,
            .content_id = if (identity == 0) 1 else identity,
            .receipt_id = receipt.batch,
            .balance = before.money,
            .variant = variant,
            .baseline = if (variant == .profit) before.money else null,
        } },
    }) catch |err| {
        if (err != error.InsufficientFunds) return err;
        try owner.session.resumeFixedDice(owner.binding.*, &state.field_state, receipt);
        state.menu.notify("You do not have enough bits to play dice.");
        return;
    };
    host.* = next;
    state.dice_game = .{
        .receipt = receipt,
        .before = before,
        .poses = if (packet) |model| model.initial_poses else @splat(.{ .center_x = 0, .center_y = 0, .angles = @splat(0) }),
    };
}

fn validateOwner(state: anytype) !Active {
    const active = state.dice_game orelse return error.MissingFieldDiceRequest;
    const owner = state.field_event orelse return error.MissingFieldDiceRequest;
    const host = state.dice_host orelse return error.MissingJourneyDiceHost;
    try validateField(state);
    if (state.mode != .field or !host.ownsFrame() or host.session == null or host.session.? != .dice) return error.InvalidJourneyDiceOwner;
    const pending = owner.session.queuedFixedDice(owner.binding.*) orelse return error.InvalidFieldDiceReceipt;
    if (!events.semanticEqual(active.receipt, pending)) return error.InvalidFieldDiceReceipt;
    if (!std.meta.eql(active.before, try facts(state))) return error.StaleJourneyDiceState;
    return active;
}

const RoundAction = enum { play, settle, finish };

fn advanceRound(
    state: anytype,
    active: *Active,
    next: *games.Host,
    model: ?*const visual.Packet,
    input: pause.Input,
    controls: Entry.Controls,
) !RoundAction {
    const session = next.session.?.dice;
    if (model) |packet| {
        if (!active.entry_audio_ready) {
            active.entry_audio_ready = true;
            return .play;
        }
        if (active.pending_exit) {
            if (active.exit_ready) return .finish;
            active.exit_ready = true;
            active.hud = null;
            active.cursor = null;
            return .play;
        }
        active.hud = if (active.payout) |payout| .{ .wager = payout.remaining_wager, .balance = payout.balance } else .{ .wager = session.wager, .balance = session.entry.balance };
        if (active.animation) |*animation| {
            active.frame = animation.tick();
            active.poses = animation.poses();
            if (animation.complete) {
                active.animation = null;
                active.aim_started = false;
                active.result = try Result.init(session, active.rolling_side orelse return error.MissingDiceThrowSide);
                active.dialogue = .{};
            }
            return .play;
        }
        if (active.result) |report| {
            active.cursor = null;
            var result = report;
            if (!result.finished()) {
                const owner = state.field_event.?;
                const name = owner.binding.player_name orelse return error.MissingSourcePartyIdentity;
                try active.dialogue.tick(&result, packet.*, controls, @backingInt(owner.session.text_speed), name);
                if (result.hand_report and result.cursor != 0) active.frame = null;
            }
            if (result.finished()) {
                active.result = null;
                active.dialogue = .{};
                switch (result.action) {
                    .start => try next.tick(.start),
                    .resume_roll => {},
                    .payout => active.frame = .{ .poses = active.poses },
                    .replay => {
                        try next.tick(.replay_tie);
                        try next.tick(.start);
                        active.frame = null;
                    },
                    .exit_wait => active.pending_exit = true,
                }
            } else active.result = result;
            return .play;
        }
    } else if (active.plain_wait != 0) {
        active.plain_wait -= 1;
        return .play;
    }

    const confirm = input.field.action;
    const cancel = input.field.cancel;
    const up = input.field.menu_direction == .up;
    const down = input.field.menu_direction == .down;
    switch (session.phase) {
        .fixed_prompt => if (model) |packet| {
            try active.dialogue.tick(&active.entry, packet.*, controls, @backingInt(state.field_event.?.session.text_speed), "");
            if (active.dialogue.phase == .finished) {
                active.result = .{ .action = .start };
                active.dialogue = .{};
            }
        } else if (cancel) {
            try next.tick(.exit);
        } else if (confirm) {
            try next.tick(.start);
        },
        .wager => if (cancel) {
            try next.tick(.cancel);
        } else if (up) {
            try next.tick(.wager_up);
        } else if (down) {
            try next.tick(.wager_down);
        } else if (input.left or input.right) {
            try next.tick(.wager_larger);
        } else if (confirm) {
            try next.tick(.wager_confirm);
        },
        .confirm => if (cancel) {
            try next.tick(.cancel);
        } else if (confirm) {
            next.tick(.start) catch |err| switch (err) {
                error.ZeroWager => active.plain_message = "Choose a wager first.",
                error.InsufficientFunds => active.plain_message = "That wager is above your balance.",
                else => return err,
            };
            if (next.session.?.dice.phase == .confirm) try next.tick(.cancel);
        },
        .dealer_roll, .player_roll => {
            const buttons: games.contracts.DiceThrowButtons = if (model != null) .{
                .up = controls.pressed.up,
                .down = controls.pressed.down,
                .left = controls.pressed.left,
                .right = controls.pressed.right,
                .confirm = controls.pressed.confirm,
                .alternate_confirm = controls.pressed.cancel,
                .other = controls.pressed.triangle or controls.pressed.square,
            } else .{ .confirm = confirm, .up = up, .down = down };
            try next.tick(.{ .dice_tick = .{ .buttons = buttons } });
            const rolled = next.session.?.dice;
            if (model) |packet| {
                active.rolling_side = session.side() orelse return error.InvalidPhase;
                try animateThrow(active, packet, rolled);
            } else {
                active.plain_message = "";
                if (rolled.last_release != null) active.plain_wait = 45;
            }
        },
        .tie_prompt => if (cancel) {
            try next.tick(.exit_tie);
        } else if (confirm) {
            try next.tick(.replay_tie);
        },
        .proposal => {
            if (model == null) return .settle;
            var payout = active.payout orelse try games.contracts.DicePayout.init(try session.propose(), session.rules.balance_cap);
            payout.tick(controls.pressed.confirm or controls.pressed.triangle);
            active.payout = payout;
            if (payout.complete) {
                const continuation = Result.afterPayout(payout.balance);
                active.result = if (continuation.finished()) null else continuation;
                active.pending_exit = continuation.finished();
                active.dialogue = .{};
                active.frame = null;
            }
        },
        .acknowledged => if (cancel or (confirm and (session.entry.variant == .fixed or
            session.consequence != .none or next.wallet.money < session.rules.minimum_balance)))
        {
            return .finish;
        } else if (confirm) {
            if (next.wallet.receipt_count == games.host.max_receipts) next.wallet.receipt_count = 0;
            try next.nextRound(try std.math.add(u64, session.entry.receipt_id, 1));
        },
        .exited => {},
    }
    return if (next.session.?.dice.phase == .exited) .finish else .play;
}

fn animateThrow(active: *Active, packet: *const visual.Packet, session: games.contracts.DiceSession) !void {
    const control = session.throw_control orelse session.last_release orelse return error.MissingDiceThrowControl;
    active.cursor = .{ .x = control.horizontal_pixels, .y = control.vertical_pixels };
    if (!active.aim_started) active.poses = packet.initial_poses;
    for (&active.poses, 0..) |*pose, index| visual.spin(pose, @intCast(control.strength), index);
    active.aim_started = true;
    active.frame = .{ .poses = active.poses };
    if (control.finished) {
        const roll = session.last_roll orelse return error.MissingDiceRoll;
        active.animation = try visual.Animation.init(packet.*, .{
            .poses = active.poses,
            .pips = roll.faces,
            .target_x = control.horizontal_pixels,
            .target_y = control.vertical_pixels,
            .strength = control.strength,
            .escaped = roll.score == 128,
        });
    }
}

fn finish(state: anytype, receipt: events.Receipt, next: *games.Host) !void {
    const owner = state.field_event.?;
    try next.finish();
    var next_event = owner.session.*;
    var next_field = state.stageField();
    next_field.progress.money = next.wallet.money;
    if (usesModel(state)) next_field.music = .area_b;
    if (next.wallet.dice_flags.fixed_won) next_field.progress.story.scenario.?.scenario[12] |= 1;
    if (next.wallet.dice_flags.profit_goal) next_field.progress.story.scenario.?.scenario[194] |= 2;
    try next_field.progress.validate();
    const random = next.draws.prng orelse return error.InvalidRandomSource;
    try next_event.resumeFixedDice(owner.binding.*, &next_field, receipt);
    owner.session.* = next_event;
    state.commitFieldTransaction(next_field);
    state.combat.random = random;
    state.dice_host.?.* = next.*;
    state.dice_game = null;
}
