//! A pending result survives save/load until its effects and receipt commit together.
const std = @import("std");
const zon_load = @import("zon_load");
const model = @import("model.zig");

pub const max_snapshot_bytes = 256 * 1024;

const schema_id = model.Id.init(model.schema) catch @compileError("mode result schema id is invalid");

pub const Pending = struct {
    result: model.Result,
    /// Digest of `result` at admission.  A mutated pending envelope is stale.
    digest: u64,
    /// Retry attempts retained across save/restore.
    attempts: u16 = 0,
};

pub const Outcome = struct {
    revision: u64,
    receipt: u64,
    owner: model.Owner,
};

pub const Host = struct {
    schema: model.Id = .{},
    content_sha256: model.Sha = .{},
    store: model.Store = .{},
    pending: ?Pending = null,

    /// Revalidate the envelope exactly as a fresh process would.  A snapshot
    /// whose pending owner no longer matches its store is rejected instead of
    /// silently dropping the owner.
    fn validate(self: Host, content: model.Sha) !void {
        if (!self.schema.eql(schema_id) or !self.schema.valid()) return error.InvalidSnapshotSchema;
        if (!self.content_sha256.eql(content)) return error.SnapshotContentMismatch;
        self.store.validate() catch |err| switch (err) {
            error.InvalidStore, error.InvalidParty, error.InvalidMember => return error.InvalidSnapshot,
        };
        const pending = self.pending orelse return;
        try pending.result.validate();
        if (model.resultDigest(pending.result) != pending.digest) return error.StaleResult;
        try verifyExpected(pending.result.expected, self.store, content);
        const index = model.ownerIndex(pending.result.owner);
        if (pending.result.expected.receipt != self.store.receipts[index]) return error.StaleReceipt;
        if (pending.result.receipt <= self.store.receipts[index]) return error.RepeatedReceipt;
        _ = try candidateAfter(self.store, pending.result);
        if (pending.attempts > model.max_retries) return error.InvalidSnapshot;
    }

    pub fn init(store: model.Store, content_sha256: model.Sha) !Host {
        if (content_sha256.isZero()) return error.StaleContent;
        store.validate() catch |err| switch (err) {
            error.InvalidStore, error.InvalidParty, error.InvalidMember => return error.InvalidStore,
        };
        return .{ .schema = schema_id, .content_sha256 = content_sha256, .store = store };
    }

    pub fn storeDigest(self: Host) u64 {
        return model.storeDigest(self.store);
    }

    /// Admit one result.  The caller keeps no transaction object: the host owns
    /// the pending owner and its exact before-facts until commit or abandon.
    pub fn begin(self: *Host, result: model.Result) !void {
        if (self.pending != null) return error.PendingOwnerBusy;
        _ = try self.checkedCandidate(result);
        self.pending = .{ .result = result, .digest = model.resultDigest(result) };
    }

    fn checkedCandidate(self: *const Host, result: model.Result) !model.Store {
        try result.validate();
        try verifyExpected(result.expected, self.store, self.content_sha256);
        const settled = self.store.receipts[model.ownerIndex(result.owner)];
        if (result.receipt <= settled) return error.RepeatedReceipt;
        if (result.expected.receipt != settled) return error.StaleReceipt;
        return candidateAfter(self.store, result);
    }

    pub fn commit(self: *Host) !Outcome {
        const pending = self.pending orelse return error.NoPendingResult;
        if (model.resultDigest(pending.result) != pending.digest) return error.StaleResult;
        self.store = try self.checkedCandidate(pending.result);
        self.pending = null;
        return .{ .revision = self.store.revision, .receipt = pending.result.receipt, .owner = pending.result.owner };
    }

    /// Retry a valid pending result after a transient failure or a restore.
    pub fn retry(self: *Host) !Outcome {
        if (self.pending) |*pending| {
            if (pending.attempts >= model.max_retries) return error.RetryExhausted;
            pending.attempts += 1;
        } else return error.NoPendingResult;
        return self.commit();
    }

    /// Explicit rejection by the host that owns the pending result.
    pub fn abandon(self: *Host, owner: model.Owner) !void {
        const pending = self.pending orelse return error.NoPendingResult;
        if (pending.result.owner != owner) return error.PendingOwnerMismatch;
        self.pending = null;
    }

    pub fn save(self: Host, allocator: std.mem.Allocator) ![]u8 {
        try self.validate(self.content_sha256);
        return zon_load.stringifyAllocOptions(allocator, self, .{ .whitespace = false, .emit_default_optional_fields = false });
    }

    pub fn load(allocator: std.mem.Allocator, bytes: []const u8, content_sha256: model.Sha) !Host {
        if (bytes.len > max_snapshot_bytes) return error.SnapshotTooLarge;
        const parsed = zon_load.parseAnyWire(Host, allocator, bytes, .{}) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return error.InvalidSnapshot,
        };
        defer parsed.deinit();
        try parsed.value.validate(content_sha256);
        return parsed.value;
    }
};

/// Revalidate every before-fact in a fixed order.  Each mismatch has its own
/// typed error so a stale quoted price is not reported as a stale result.
pub fn verifyExpected(expected: model.Expected, store: model.Store, content: model.Sha) !void {
    if (!expected.content_sha256.eql(content)) return error.StaleContent;
    if (expected.revision != store.revision) return error.StaleRevision;
    if (expected.money != store.money) return error.StaleMoney;
    if (expected.price) |price| {
        if (store.price_quote == null or store.price_quote.? != price) return error.StalePrice;
    }
    if (expected.roster != model.rosterDigest(store)) return error.StaleRoster;
    if (expected.ledger != model.ledgerDigest(store)) return error.StaleLedger;
    if (expected.story != model.storyDigest(store)) return error.StaleStory;
    if (!std.meta.eql(expected.camera, store.camera)) return error.StaleCamera;
    if (expected.pending_owner != null) return error.StalePendingOwner;
    // An optional-game result pins the mode projection; every other family
    // leaves `mode` at zero and is unaffected by these facts.
    if (expected.mode != 0 and expected.mode != model.modeDigest(store)) return error.StaleMode;
}

fn candidateAfter(store: model.Store, result: model.Result) !model.Store {
    var candidate = store;
    for (result.effects[0..result.effect_count]) |effect| try effect.apply(&candidate);
    candidate.revision = std.math.add(u64, result.expected.revision, 1) catch return error.InvalidResult;
    candidate.receipts[model.ownerIndex(result.owner)] = result.receipt;
    candidate.validate() catch |err| switch (err) {
        error.InvalidStore, error.InvalidParty, error.InvalidMember => return error.InvalidResult,
    };
    return candidate;
}
