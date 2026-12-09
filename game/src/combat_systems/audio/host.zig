//! The host between a committed source audio request and the
//! platform service.
//!
//! The host owns the request ledger, the receipt ledger, the stream/sequence/
//! bank/score owners, the device-operation order and the cleanup order.  It
//! plays nothing: `Port` is a logical device contract, and the only committed
//! implementations are the headless recorder and the no-device waiter.
//!
//! The planner is a comptime type implementing the documented protocol
//! (`requestBank`, `requestScore`, `requestVolume`, `requestCue`,
//! `requestSequenceOpen`, `service`, `pending`, `pendingSequence`, `complete`,
//! `completeSequence`, `stopCueContext`, `voiceActive`, `activeVoices`,
//! `activeSequenceVoices`, `generationValue`, `snapshot`, `restore`).  the host binds
//! the accepted audio-planner engine through an adapter over that protocol; until then
//! `Unbound` refuses every modeled request and the host keeps it pending.
//!
//! Non-negotiables encoded here:
//!
//!   * one committed source event -> one logical request; a repeated delivery is
//!     `DuplicateRequest` and a non-changing cue is `NoStateChange`, with no
//!     second planner call, device operation or receipt;
//!   * replacement is stop-then-start, and a stop with no stream is not a
//!     request;
//!   * a modeled request without its completion token stays pending: no receipt,
//!     no scene acknowledgement, no owner;
//!   * a wrong token is refused before the planner mutates state;
//!   * no device is a waiver: acknowledge the scene once, record
//!     `playback=unavailable`, install no owner, keep gameplay running;
//!   * cleanup is stop -> volume restore -> loop disable -> bank close (only with
//!     no pending transfer) -> score/sequence retention.

const std = @import("std");
const events = @import("events.zig");
const plan = @import("plan.zig");
const trace_mod = @import("trace.zig");

pub const Request = struct {
    batch: u64,
    command: u16,
    origin: u16,
};

pub const Disposition = enum {
    accepted_stream,
    pending,
    gated,
    applied,
    candidate,
    waived_no_device,
    refused_unmodeled,
    refused_unmapped,
};

pub const Service = enum { accepted, pending, waived };
pub const Playback = enum { not_attempted, unavailable, refused };

pub const Receipt = struct {
    service: Service,
    playback: Playback,
    disposition: Disposition,
};

pub const SceneSink = struct {
    context: *anyopaque,
    acknowledge_fn: *const fn (context: *anyopaque, batch: u64, origin: u16) anyerror!void,

    pub fn acknowledge(self: SceneSink, batch: u64, origin: u16) !void {
        return self.acknowledge_fn(self.context, batch, origin);
    }
};

/// Logical device contract.  The production adapter (module) forwards these to
/// `opening_audio_platform.Player`; this campaign commits only a headless
/// recorder (`available = true`) and a no-device waiter (`available = false`).
pub const Port = struct {
    available: bool,

    pub fn start(self: Port, track: []const u8) !void {
        _ = track;
        if (!self.available) return error.AudioDeviceUnavailable;
    }

    pub fn stop(self: Port, track: []const u8) !void {
        _ = track;
        if (!self.available) return error.AudioDeviceUnavailable;
    }

    pub fn volume(self: Port, value: u16) !void {
        _ = value;
        if (!self.available) return error.AudioDeviceUnavailable;
    }

    pub fn loop(self: Port, enabled: bool) !void {
        _ = enabled;
        if (!self.available) return error.AudioDeviceUnavailable;
    }
};

pub const BankOwner = struct {
    request: u8,
    slot: u8,
    generation: u32,
};

pub const Owners = struct {
    stream: ?[]const u8 = null,
    sequence: ?u32 = null,
    bank: ?BankOwner = null,
    score: ?u8 = null,
    voices: usize = 0,
};

const ledger_capacity = 16;

const RequestKey = struct {
    batch: u64,
    origin: u16,
    command: u16,
};

const RequestLedger = struct {
    items: [ledger_capacity]RequestKey = undefined,
    len: usize = 0,

    fn contains(self: *const RequestLedger, key: RequestKey) bool {
        for (self.items[0..self.len]) |item| {
            if (item.batch == key.batch and item.origin == key.origin and item.command == key.command) return true;
        }
        return false;
    }

    fn add(self: *RequestLedger, key: RequestKey) !void {
        if (self.len == ledger_capacity) return error.LedgerFull;
        self.items[self.len] = key;
        self.len += 1;
    }
};

const ReceiptEntry = struct {
    batch: u64,
    origin: u16,
    service: Service,
};

const ReceiptLedger = struct {
    items: [ledger_capacity]ReceiptEntry = undefined,
    len: usize = 0,

    fn set(self: *ReceiptLedger, entry: ReceiptEntry) !void {
        for (self.items[0..self.len]) |*item| {
            if (item.batch == entry.batch and item.origin == entry.origin) {
                item.service = entry.service;
                return;
            }
        }
        if (self.len == ledger_capacity) return error.LedgerFull;
        self.items[self.len] = entry;
        self.len += 1;
    }

    fn get(self: *const ReceiptLedger, batch: u64, origin: u16) ?Service {
        for (self.items[0..self.len]) |entry| {
            if (entry.batch == batch and entry.origin == origin) return entry.service;
        }
        return null;
    }
};

const PendingKind = enum { bank, score };

const PendingReceipt = struct {
    batch: u64,
    origin: u16,
    kind: PendingKind,
    key: u16,
};

const PendingLedger = struct {
    items: [ledger_capacity]PendingReceipt = undefined,
    len: usize = 0,

    fn add(self: *PendingLedger, entry: PendingReceipt) !void {
        if (self.len == ledger_capacity) return error.LedgerFull;
        self.items[self.len] = entry;
        self.len += 1;
    }

    fn take(self: *PendingLedger, kind: PendingKind, key: u16) ?PendingReceipt {
        var index: usize = 0;
        while (index < self.len) : (index += 1) {
            const item = self.items[index];
            if (item.kind == kind and item.key == key) {
                var shift = index;
                while (shift + 1 < self.len) : (shift += 1) self.items[shift] = self.items[shift + 1];
                self.len -= 1;
                return item;
            }
        }
        return null;
    }
};

pub const Class = enum { stream, bank, score, volume, cue_candidate, unmodeled, unmapped };

pub const Classification = struct {
    class: Class,
    family: u8,
    blocker: ?[]const u8 = null,
};

const DeviceOp = enum { score_start, score_stop };

fn reasonText(err: anyerror) []const u8 {
    return switch (err) {
        error.PlannerUnbound => "unbound",
        error.WrongTransferOwner => "wrong_transfer_owner",
        error.WrongTransferChunk => "wrong_transfer_chunk",
        error.WrongTransferKind => "wrong_transfer_kind",
        error.NoPendingTransfer => "no_pending_transfer",
        error.UnknownResource => "unknown_resource",
        error.UnknownScore => "unknown_score",
        error.UnknownRequest => "unknown_request",
        error.UnknownAction => "unknown_action",
        error.QueueFull => "queue_full",
        error.LoaderBusy => "loader_busy",
        error.NoDesiredScore => "no_desired_score",
        error.ScoreNotAdmissible => "score_not_admissible",
        error.BankNotResident => "bank_not_resident",
        error.UnmodeledAction => "unmodeled_action",
        error.UnmodeledFamily => "unmodeled_family",
        error.UnadmittedCueOperand => "unadmitted_cue_operand",
        error.InvalidVoiceCount => "invalid_voice_count",
        error.AudioDeviceUnavailable => "audio_device_unavailable",
        else => @errorName(err),
    };
}

fn optionalEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return std.mem.eql(u8, a.?, b.?);
}

fn ownersEql(a: ?Owners, b: ?Owners) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    const left = a.?;
    const right = b.?;
    if (!optionalEql(left.stream, right.stream)) return false;
    if (left.sequence != right.sequence) return false;
    if (left.score != right.score) return false;
    if (left.voices != right.voices) return false;
    if (left.bank == null and right.bank == null) return true;
    if (left.bank == null or right.bank == null) return false;
    return left.bank.?.request == right.bank.?.request and
        left.bank.?.slot == right.bank.?.slot and
        left.bank.?.generation == right.bank.?.generation;
}

fn pendingEql(a: ?events.Pending, b: ?events.Pending) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    const left = a.?;
    const right = b.?;
    return left.kind == right.kind and
        left.request == right.request and
        left.generation == right.generation and
        left.chunk == right.chunk and
        std.mem.eql(u8, left.phase, right.phase);
}

/// Restart value of one host: the ledgers and owners the host interpreted from
/// planner events, plus the planner's own restart value.
///
/// Capture is a plain copy; restore validates the captured value before
/// installing it, so a corrupt restart cannot replay a scene acknowledgement.
fn HostSnapshot(comptime Planner: type) type {
    return struct {
        const Self = @This();

        owners: Owners,
        requests: RequestLedger,
        receipts: ReceiptLedger,
        pending_receipts: PendingLedger,
        planner: Planner.Snapshot,

        fn capture(host: anytype) Self {
            return .{
                .owners = host.owners,
                .requests = host.requests,
                .receipts = host.receipts,
                .pending_receipts = host.pending_receipts,
                .planner = host.planner.snapshot(),
            };
        }

        fn apply(state: Self, host: anytype) !void {
            if (state.requests.len > ledger_capacity or
                state.receipts.len > ledger_capacity or
                state.pending_receipts.len > ledger_capacity)
            {
                return error.CorruptSnapshot;
            }
            if (state.owners.bank) |bank| {
                if (host.content.bankRecord(bank.request) == null or bank.slot > 2) return error.CorruptSnapshot;
            }
            if (state.owners.score) |cue| {
                if (host.content.scoreRecord(cue) == null) return error.CorruptSnapshot;
            }
            var restored = host.*;
            try restored.planner.restore(state.planner);
            restored.owners = state.owners;
            restored.requests = state.requests;
            restored.receipts = state.receipts;
            restored.pending_receipts = state.pending_receipts;
            restored.last_owner = null;
            restored.syncVoices();
            try restored.emitPending(true);
            host.* = restored;
        }
    };
}

/// Trace emitter: owns the row grammar of the gate and the dedupe cursors for
/// the derived `pending` and `owner` rows.
const TraceLog = struct {
    sink: *trace_mod.Trace,

    fn request(self: TraceLog, input: Request, family: u8, name: []const u8, disposition: Disposition, track: ?[]const u8) !void {
        try self.sink.append(
            "request batch={d} command=0x{X:0>4} origin={d} family={d} plan={s} disposition={s} track={s}",
            .{ input.batch, input.command, input.origin, family, name, @tagName(disposition), track orelse "-" },
        );
    }

    fn call(self: TraceLog, op: []const u8, arg: ?[]const u8, outcome: []const u8) !void {
        try self.sink.append("call op={s} arg={s} outcome={s}", .{ op, arg orelse "-", outcome });
    }

    fn pending(self: TraceLog, row: events.Pending) !void {
        try self.sink.append(
            "pending kind={s} request=0x{X:0>2} generation={d} chunk={d} phase={s}",
            .{ @tagName(row.kind), row.request, row.generation, row.chunk, row.phase },
        );
    }

    fn device(self: TraceLog, op: []const u8, track: ?[]const u8, value: u16) !void {
        try self.sink.append("device op={s} track={s} value={d}", .{ op, track orelse "-", value });
    }

    fn owner(self: TraceLog, owners: Owners) !void {
        var buffer: [160]u8 = undefined;
        var cursor: usize = 0;
        const head = try std.fmt.bufPrint(buffer[cursor..], "owner stream={s} sequence=", .{owners.stream orelse "-"});
        cursor += head.len;
        if (owners.sequence) |generation| {
            const part = try std.fmt.bufPrint(buffer[cursor..], "{d}", .{generation});
            cursor += part.len;
        } else {
            buffer[cursor] = '-';
            cursor += 1;
        }
        const bank_head = try std.fmt.bufPrint(buffer[cursor..], " bank=", .{});
        cursor += bank_head.len;
        if (owners.bank) |bank| {
            const part = try std.fmt.bufPrint(buffer[cursor..], "0x{X:0>2}:{d}:{d}", .{ bank.request, bank.slot, bank.generation });
            cursor += part.len;
        } else {
            buffer[cursor] = '-';
            cursor += 1;
        }
        const score_head = try std.fmt.bufPrint(buffer[cursor..], " score=", .{});
        cursor += score_head.len;
        if (owners.score) |cue| {
            const part = try std.fmt.bufPrint(buffer[cursor..], "{d}", .{cue});
            cursor += part.len;
        } else {
            buffer[cursor] = '-';
            cursor += 1;
        }
        const tail = try std.fmt.bufPrint(buffer[cursor..], " voices={d}", .{owners.voices});
        cursor += tail.len;
        try self.sink.append("{s}", .{buffer[0..cursor]});
    }

    fn receipt(self: TraceLog, input: Request, service_kind: Service, playback: Playback) !void {
        try self.sink.append(
            "receipt batch={d} origin={d} service={s} playback={s}",
            .{ input.batch, input.origin, @tagName(service_kind), @tagName(playback) },
        );
    }

    fn refuse(self: TraceLog, reason: []const u8) !void {
        try self.sink.append("refuse reason={s}", .{reason});
    }

    fn note(self: TraceLog, comptime fmt: []const u8, args: anytype) !void {
        var buffer: [96]u8 = undefined;
        const text = try std.fmt.bufPrint(&buffer, fmt, args);
        try self.sink.append("note {s}", .{text});
    }

    fn pendingChanged(self: TraceLog, last: *?events.Pending, row: ?events.Pending, force: bool) !void {
        if (!force and pendingEql(row, last.*)) return;
        if (row) |value| try self.pending(value);
        last.* = row;
    }

    fn ownerChanged(self: TraceLog, last: *?Owners, owners: Owners, force: bool) !void {
        if (!force and ownersEql(owners, last.*)) return;
        try self.owner(owners);
        last.* = owners;
    }
};

/// Device-operation order: the port call and its trace row are one act.
const DeviceService = struct {
    port: Port,
    log: TraceLog,

    fn start(self: DeviceService, track: []const u8) !void {
        try self.port.start(track);
        try self.log.device("start", track, 0);
    }

    fn stop(self: DeviceService, track: []const u8) !void {
        try self.port.stop(track);
        try self.log.device("stop", track, 0);
    }

    fn volume(self: DeviceService, value: u16) !void {
        try self.port.volume(value);
        try self.log.device("volume", null, value);
    }

    fn loop(self: DeviceService, enabled: bool) !void {
        try self.port.loop(enabled);
        try self.log.device("loop", null, 0);
    }
};

/// Borrowed view of the three ledgers the host writes and reads.
const LedgerBook = struct {
    requests: *RequestLedger,
    receipts: *ReceiptLedger,
    pending: *PendingLedger,

    fn containsRequest(self: LedgerBook, key: RequestKey) bool {
        return self.requests.contains(key);
    }

    fn addRequest(self: LedgerBook, key: RequestKey) !void {
        try self.requests.add(key);
    }

    fn setReceipt(self: LedgerBook, entry: ReceiptEntry) !void {
        try self.receipts.set(entry);
    }

    fn serviceFor(self: LedgerBook, batch: u64, origin: u16) ?Service {
        return self.receipts.get(batch, origin);
    }

    fn addPendingReceipt(self: LedgerBook, request: Request, kind: PendingKind, key: u16) !void {
        try self.pending.add(.{
            .batch = request.batch,
            .origin = request.origin,
            .kind = kind,
            .key = key,
        });
        try self.receipts.set(.{ .batch = request.batch, .origin = request.origin, .service = .pending });
    }

    fn takePendingReceipt(self: LedgerBook, kind: PendingKind, key: u16) ?PendingReceipt {
        return self.pending.take(kind, key);
    }
};

/// Receipt writing: trace, ledger, scene acknowledgement, in that source order.
const ReceiptFlow = struct {
    fn finish(host: anytype, request: Request, service_kind: Service, playback: Playback, disposition: Disposition) !Receipt {
        try host.log().receipt(request, service_kind, playback);
        try host.book().setReceipt(.{ .batch = request.batch, .origin = request.origin, .service = service_kind });
        try host.log().sink.append("ack batch={d} origin={d}", .{ request.batch, request.origin });
        host.scene.acknowledge(request.batch, request.origin) catch |err| {
            try host.log().refuse("scene_receipt_rejected");
            return err;
        };
        return .{ .service = service_kind, .playback = playback, .disposition = disposition };
    }

    fn resolvePending(host: anytype, kind: PendingKind, key: u16) !void {
        const entry = host.book().takePendingReceipt(kind, key) orelse return;
        _ = try finish(
            host,
            .{ .batch = entry.batch, .command = 0, .origin = entry.origin },
            .accepted,
            .not_attempted,
            .pending,
        );
    }
};

/// Request admission and the planner calls one committed source event maps to.
const RequestFlow = struct {
    fn commit(host: anytype, request: Request) !Receipt {
        if (request.batch == 0 or request.origin == 0) {
            try host.log().refuse("invalid_request");
            return error.InvalidRequest;
        }
        const key = RequestKey{ .batch = request.batch, .origin = request.origin, .command = request.command };
        if (host.book().containsRequest(key)) {
            try host.log().refuse("duplicate_request");
            return error.DuplicateRequest;
        }
        const class = classifyCommand(host.content, request.command);
        if (class.class == .stream) return commitStream(host, request, class);
        try host.book().addRequest(key);
        switch (class.class) {
            .unmodeled, .unmapped => {
                const disposition: Disposition = if (class.class == .unmodeled) .refused_unmodeled else .refused_unmapped;
                try host.log().request(request, class.family, @tagName(class.class), disposition, null);
                return ReceiptFlow.finish(host, request, .waived, .refused, disposition);
            },
            else => {},
        }
        return commitPlanned(host, request, class);
    }

    fn commitStream(host: anytype, request: Request, class: Classification) !Receipt {
        const cue = host.content.cueCommand(request.command).?;
        const target = cue.track;
        if (optionalEql(target, host.owners.stream)) {
            try host.log().refuse("no_state_change");
            return error.NoStateChange;
        }
        try host.book().addRequest(.{ .batch = request.batch, .origin = request.origin, .command = request.command });
        if (!host.port.available) {
            try host.log().request(request, class.family, "stream", .waived_no_device, target);
            try host.log().refuse("audio_device_unavailable");
            return ReceiptFlow.finish(host, request, .waived, .unavailable, .waived_no_device);
        }
        try host.log().request(request, class.family, "stream", .accepted_stream, target);
        if (host.owners.stream) |previous| try host.device().stop(previous);
        if (target) |next| try host.device().start(next);
        host.owners.stream = target;
        const receipt = try ReceiptFlow.finish(host, request, .accepted, .not_attempted, .accepted_stream);
        try host.emitOwner(false);
        return receipt;
    }

    fn commitPlanned(host: anytype, request: Request, class: Classification) !Receipt {
        const key: u16 = switch (class.class) {
            .bank, .score, .volume => @as(u16, request.command & 0xFF),
            else => request.command,
        };
        switch (class.class) {
            .bank => {
                var effects = events.PlanEffects{};
                const outcome = host.planner.requestBank(@intCast(request.command & 0xFF), &effects) catch |err| {
                    return refusal(host, request, class, "request_bank", bankArg(request.command), err);
                };
                const disposition: Disposition = if (outcome == .gated) .gated else .pending;
                try host.log().request(request, class.family, "bank", disposition, null);
                try host.log().call("request_bank", bankArg(request.command), if (outcome == .gated) "gated" else "accepted");
                if (outcome == .gated) return ReceiptFlow.finish(host, request, .waived, .refused, .gated);
                try host.book().addPendingReceipt(request, .bank, key);
                try host.drain(effects.slice());
                try host.emitPending(false);
                return .{ .service = .pending, .playback = .not_attempted, .disposition = .pending };
            },
            .score => {
                var effects = events.PlanEffects{};
                host.planner.requestScore(@intCast(request.command & 0xFF), &effects) catch |err| {
                    return refusal(host, request, class, "request_score", cueArg(request.command), err);
                };
                try host.log().request(request, class.family, "score", .pending, null);
                try host.log().call("request_score", cueArg(request.command), "queued");
                try host.book().addPendingReceipt(request, .score, key);
                try host.drain(effects.slice());
                try host.emitPending(false);
                return .{ .service = .pending, .playback = .not_attempted, .disposition = .pending };
            },
            .volume => {
                var effects = events.PlanEffects{};
                host.planner.requestVolume(request.command, 24, &effects) catch |err| {
                    return refusal(host, request, class, "request_volume", commandArg(request.command), err);
                };
                try host.log().request(request, class.family, "volume", .applied, null);
                try host.log().call("request_volume", commandArg(request.command), "applied");
                try host.drain(effects.slice());
                return ReceiptFlow.finish(host, request, .accepted, .not_attempted, .applied);
            },
            .cue_candidate => {
                var effects = events.PlanEffects{};
                host.planner.requestCue(request.command, &effects) catch |err| {
                    return refusal(host, request, class, "request_cue", commandArg(request.command), err);
                };
                try host.log().request(request, class.family, "cue_candidate", .candidate, null);
                try host.log().call("request_cue", commandArg(request.command), "recorded");
                try host.drain(effects.slice());
                return ReceiptFlow.finish(host, request, .accepted, .not_attempted, .candidate);
            },
            else => unreachable,
        }
    }

    fn refusal(host: anytype, request: Request, class: Classification, op: []const u8, arg: ?[]const u8, err: anyerror) !Receipt {
        if (err == error.PlannerUnbound) {
            try host.log().request(request, class.family, @tagName(class.class), .pending, null);
            try host.log().call(op, arg, "unbound");
            switch (class.class) {
                .bank => try host.book().addPendingReceipt(request, .bank, @intCast(request.command & 0xFF)),
                .score => try host.book().addPendingReceipt(request, .score, @intCast(request.command & 0xFF)),
                else => try host.book().setReceipt(.{
                    .batch = request.batch,
                    .origin = request.origin,
                    .service = .pending,
                }),
            }
            return .{ .service = .pending, .playback = .not_attempted, .disposition = .pending };
        }
        try host.log().request(request, class.family, @tagName(class.class), .refused_unmapped, null);
        try host.log().call(op, arg, reasonText(err));
        return ReceiptFlow.finish(host, request, .waived, .refused, .refused_unmapped);
    }
};

/// Frame service: planner progress, effect drain and derived-row emission.
const FrameFlow = struct {
    fn service(host: anytype) !void {
        var effects = events.PlanEffects{};
        host.planner.service(&effects) catch |err| {
            try host.log().call("service", null, reasonText(err));
            if (err == error.PlannerUnbound) return;
            return err;
        };
        try host.log().call("service", null, "ok");
        try host.drain(effects.slice());
        try host.emitPending(false);
        try host.emitOwner(false);
    }

    fn openSequence(host: anytype) !void {
        var effects = events.PlanEffects{};
        host.planner.requestSequenceOpen(&effects) catch |err| {
            try host.log().call("request_sequence_open", null, reasonText(err));
            if (err == error.PlannerUnbound) return;
            return err;
        };
        try host.log().call("request_sequence_open", null, "accepted");
        try host.drain(effects.slice());
    }

    fn complete(host: anytype, token: events.Token) !void {
        var effects = events.PlanEffects{};
        host.planner.complete(token, &effects) catch |err| {
            try host.log().refuse(reasonText(err));
            return err;
        };
        try host.log().call("complete", @tagName(token.kind), "ok");
        try host.drain(effects.slice());
        try host.emitPending(false);
        try host.emitOwner(false);
    }

    fn completeSequence(host: anytype, token: events.Token) !void {
        var effects = events.PlanEffects{};
        host.planner.completeSequence(token, &effects) catch |err| {
            try host.log().refuse(reasonText(err));
            return err;
        };
        try host.log().call("complete_sequence", @tagName(token.kind), "ok");
        try host.drain(effects.slice());
        try host.emitPending(false);
        try host.emitOwner(false);
    }

    /// Apply one planner effect batch to the owner/device ledgers, then settle
    /// the derived receipt rows; device order is batch order.
    fn drain(host: anytype, list: []const events.Event) !void {
        var devices: [8]struct { op: DeviceOp, cue: u8 } = undefined;
        var device_len: usize = 0;
        var resolved: [4]struct { kind: PendingKind, key: u16 } = undefined;
        var resolved_len: usize = 0;
        var owner_changed = false;
        for (list) |event| {
            switch (event) {
                .bank_close => |value| {
                    if (host.owners.bank) |bank| {
                        if (bank.slot == value.slot) {
                            host.owners.bank = null;
                            owner_changed = true;
                        }
                    }
                },
                .bank_open => |value| {
                    host.owners.bank = .{ .request = value.request, .slot = value.slot, .generation = value.generation };
                    owner_changed = true;
                },
                .bank_loaded => |value| {
                    host.owners.bank = .{ .request = value.request, .slot = value.slot, .generation = value.generation };
                    if (resolved_len < resolved.len) {
                        resolved[resolved_len] = .{ .kind = .bank, .key = value.request };
                        resolved_len += 1;
                    }
                    owner_changed = true;
                },
                .score_play => |value| {
                    host.owners.score = value.cue;
                    if (device_len < devices.len) {
                        devices[device_len] = .{ .op = .score_start, .cue = value.cue };
                        device_len += 1;
                    }
                    if (resolved_len < resolved.len) {
                        resolved[resolved_len] = .{ .kind = .score, .key = value.cue };
                        resolved_len += 1;
                    }
                    owner_changed = true;
                },
                .score_select => |value| {
                    host.owners.score = value.cue;
                    owner_changed = true;
                },
                .score_clear => {
                    if (host.owners.score) |cue| {
                        if (device_len < devices.len) {
                            devices[device_len] = .{ .op = .score_stop, .cue = cue };
                            device_len += 1;
                        }
                    }
                    host.owners.score = null;
                    owner_changed = true;
                },
                .voice_reset => owner_changed = true,
                .sequences_open => {
                    host.owners.sequence = host.planner.generationValue();
                    owner_changed = true;
                },
                else => {},
            }
        }
        for (devices[0..device_len]) |device| {
            switch (device.op) {
                .score_start => try host.log().device("score_start", null, device.cue),
                .score_stop => try host.log().device("score_stop", null, device.cue),
            }
        }
        if (owner_changed) {
            host.syncVoices();
            try host.emitOwner(false);
        }
        for (resolved[0..resolved_len]) |entry| try ReceiptFlow.resolvePending(host, entry.kind, entry.key);
    }
};

/// Cleanup order the host must not reorder: stop, volume restore, loop
/// disable, bank close (only with no pending transfer), score/sequence
/// retention.
const CleanupFlow = struct {
    fn cleanup(host: anytype) !void {
        var effects = events.PlanEffects{};
        try host.planner.stopCueContext(&effects);
        try host.drain(effects.slice());
        if (host.owners.stream != null) {
            if (host.port.available) {
                try host.device().stop(host.owners.stream.?);
            } else {
                try host.log().refuse("audio_device_unavailable");
            }
            host.owners.stream = null;
        }
        if (host.port.available) {
            try host.device().volume(host.content.policy.configured_volume);
            try host.device().loop(false);
        } else {
            try host.log().refuse("audio_device_unavailable");
            try host.log().refuse("audio_device_unavailable");
        }
        if (host.owners.bank) |bank| {
            if (host.pendingRequest() != null) {
                try host.log().refuse("pending_transfer_blocks_bank_close");
            } else {
                try host.log().note("bank_closed request=0x{X:0>2}", .{bank.request});
                host.owners.bank = null;
            }
        }
        if (host.owners.score != null) try host.log().refuse("score_stop_entry_point_missing");
        if (host.owners.sequence != null) try host.log().note("sequence_owner_retained", .{});
        host.syncVoices();
        if (host.sequence_voices > 0 and host.owners.score == null) {
            try host.log().refuse("voice_release_requires_score_stop");
        }
        try host.emitOwner(true);
    }
};

/// The host between a committed request and the platform service.
///
/// The type only holds the state and the public seam; admission and planner
/// calls live in `RequestFlow`, frame progress in `FrameFlow`, receipt writing
/// in `ReceiptFlow`, cleanup in `CleanupFlow`, tracing in `TraceLog`, device
/// order in `DeviceService`, ledgers in `LedgerBook` and restart in
/// `HostSnapshot`.
pub fn Host(comptime Planner: type) type {
    return struct {
        const Self = @This();

        content: *const plan.Content,
        planner: Planner,
        port: Port,
        trace: *trace_mod.Trace,
        scene: SceneSink,
        owners: Owners = .{},
        requests: RequestLedger = .{},
        receipts: ReceiptLedger = .{},
        pending_receipts: PendingLedger = .{},
        sequence_voices: usize = 0,
        last_pending: ?events.Pending = null,
        last_owner: ?Owners = null,

        pub const Snapshot = HostSnapshot(Planner);

        pub fn init(
            content: *const plan.Content,
            planner: Planner,
            port: Port,
            trace: *trace_mod.Trace,
            scene: SceneSink,
        ) Self {
            var self = Self{
                .content = content,
                .planner = planner,
                .port = port,
                .trace = trace,
                .scene = scene,
            };
            self.syncVoices();
            return self;
        }

        // -- borrowed helpers ---------------------------------------------

        fn log(self: *const Self) TraceLog {
            return .{ .sink = self.trace };
        }

        fn device(self: *const Self) DeviceService {
            return .{ .port = self.port, .log = self.log() };
        }

        fn book(self: *Self) LedgerBook {
            return .{ .requests = &self.requests, .receipts = &self.receipts, .pending = &self.pending_receipts };
        }

        fn syncVoices(self: *Self) void {
            self.owners.voices = self.planner.activeVoices();
            self.sequence_voices = self.planner.activeSequenceVoices();
        }

        fn emitPending(self: *Self, force: bool) !void {
            try self.log().pendingChanged(&self.last_pending, self.pendingRequest(), force);
        }

        fn emitOwner(self: *Self, force: bool) !void {
            try self.log().ownerChanged(&self.last_owner, self.owners, force);
        }

        fn drain(self: *Self, list: []const events.Event) !void {
            try FrameFlow.drain(self, list);
        }

        // -- planner access ----------------------------------------------

        pub fn pendingRequest(self: *const Self) ?events.Pending {
            if (self.planner.pending()) |pending| return pending;
            return self.planner.pendingSequence();
        }

        // -- request ------------------------------------------------------

        pub fn commit(self: *Self, request: Request) !Receipt {
            return RequestFlow.commit(self, request);
        }

        // -- frame service ------------------------------------------------

        pub fn service(self: *Self) !void {
            return FrameFlow.service(self);
        }

        pub fn openSequence(self: *Self) !void {
            return FrameFlow.openSequence(self);
        }

        pub fn complete(self: *Self, token: events.Token) !void {
            return FrameFlow.complete(self, token);
        }

        pub fn completeSequence(self: *Self, token: events.Token) !void {
            return FrameFlow.completeSequence(self, token);
        }

        // -- cleanup ------------------------------------------------------

        pub fn cleanup(self: *Self) !void {
            return CleanupFlow.cleanup(self);
        }

        pub fn serviceFor(self: *const Self, batch: u64, origin: u16) ?Service {
            return self.receipts.get(batch, origin);
        }

        // -- restart ------------------------------------------------------

        pub fn snapshot(self: *Self) Snapshot {
            return Snapshot.capture(self);
        }

        pub fn restore(self: *Self, state: Snapshot) !void {
            return state.apply(self);
        }
    };
}

fn bankArg(command: u16) ?[]const u8 {
    const buffer = struct {
        var storage: [5]u8 = undefined;
    };
    const text = std.fmt.bufPrint(&buffer.storage, "0x{X:0>2}", .{@as(u8, @intCast(command & 0xFF))}) catch return null;
    return text;
}

fn cueArg(command: u16) ?[]const u8 {
    const buffer = struct {
        var storage: [4]u8 = undefined;
    };
    const text = std.fmt.bufPrint(&buffer.storage, "{d}", .{@as(u8, @intCast(command & 0xFF))}) catch return null;
    return text;
}

fn commandArg(command: u16) ?[]const u8 {
    const buffer = struct {
        var storage: [7]u8 = undefined;
    };
    const text = std.fmt.bufPrint(&buffer.storage, "0x{X:0>4}", .{command}) catch return null;
    return text;
}

/// Public classification used by the gate: the host routes on exactly this.
pub fn classifyCommand(content: *const plan.Content, command: u16) Classification {
    const family_index: u8 = @intCast(command >> 8);
    if (content.cueCommand(command) != null) {
        return .{ .class = .stream, .family = family_index };
    }
    const low: u8 = @intCast(command & 0xFF);
    const family = content.family(family_index) orelse
        return .{ .class = .unmapped, .family = family_index, .blocker = "family_slot_unmapped" };
    if (std.mem.eql(u8, family.planner, "bank_and_volume")) {
        if (low >= 0x21 and low <= 0x4F) return .{ .class = .bank, .family = family_index };
        if (low == 0xB0 or low == 0xB1) return .{ .class = .volume, .family = family_index };
        return .{ .class = .unmodeled, .family = family_index, .blocker = "control_subcommand_unmodeled" };
    }
    if (std.mem.eql(u8, family.planner, "score")) {
        if (content.scoreRecord(low) != null) return .{ .class = .score, .family = family_index };
        return .{ .class = .unmodeled, .family = family_index, .blocker = family.blocker };
    }
    if (std.mem.eql(u8, family.planner, "cue_request")) {
        if (content.isCueOperand(command)) return .{ .class = .cue_candidate, .family = family_index };
        return .{ .class = .unmodeled, .family = family_index, .blocker = "cue_operand_semantics_unmodeled" };
    }
    return .{ .class = .unmodeled, .family = family_index, .blocker = family.blocker };
}
