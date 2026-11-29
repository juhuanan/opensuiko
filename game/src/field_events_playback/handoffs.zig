const std = @import("std");
const field = @import("field");
const events = @import("../field_events.zig");
const runtime = @import("event_runtime");
const validate = @import("../field_events_validate.zig").validate;

const Session = events.Session;
const Binding = events.Binding;
const semanticEqual = events.semanticEqual;

fn pendingGameplayRequest(self: *const Session, binding: Binding) ?events.GameplayRequest {
    const owner = if (self.instance) |*value| value else return null;
    const effect = owner.pendingEffect(binding.content) orelse return null;
    const receipt: events.Receipt = .{
        .content_sha256 = owner.content_sha256,
        .program = owner.program_id,
        .instance = self.serial,
        .batch = owner.pending.?.batch.id,
    };
    return switch (effect.operation) {
        .start_battle => |battle| .{ .battle = .{
            .id = battle.id,
            .defeat_target = if (battle.defeat == .branch) battle.defeat.branch else null,
            .defeat_ends_run = battle.defeat == .end_run,
            .receipt = receipt,
        } },
        .fixed_dice => .{ .dice = receipt },
        .party_select => .{ .party_selection = receipt },
        .item_overload => |item| .{ .item_overload = .{ .item_name = item, .receipt = receipt } },
        .field_music => |music| .{ .field_music = music },
        else => null,
    };
}

pub fn queuedGameplayRequest(self: *const Session, binding: Binding) ?events.GameplayRequest {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    if (request == .battle and !std.mem.eql(u8, self.pending_battle orelse return null, request.battle.id)) return null;
    return request;
}

fn battleRequest(self: *const Session, binding: Binding) ?events.BattleRequest {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    return if (request == .battle) request.battle else null;
}

pub fn queuedBattle(self: *const Session, binding: Binding) ?events.BattleRequest {
    const request = queuedGameplayRequest(self, binding) orelse return null;
    return if (request == .battle) request.battle else null;
}

pub fn takeBattle(self: *Session, binding: Binding) ?events.BattleRequest {
    const request = queuedBattle(self, binding) orelse return null;
    self.pending_battle = null;
    return request;
}

pub fn queuedFixedDice(self: *const Session, binding: Binding) ?events.Receipt {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    return if (request == .dice) request.dice else null;
}

pub fn queuedItemOverload(self: *const Session, binding: Binding) ?events.ItemOverloadRequest {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    return if (request == .item_overload) request.item_overload else null;
}

pub fn resumeItemOverload(self: *Session, binding: Binding, state: *field.State, completed: events.Receipt) !void {
    try validate(self, binding);
    const request = queuedItemOverload(self, binding) orelse return error.MissingItemOverload;
    if (!semanticEqual(request.receipt, completed)) return error.InvalidItemOverloadReceipt;
    var story = state.progress.story.scenario orelse return error.MissingSourceStoryState;
    try self.validateStory(&story);
    var next = self.*;
    try runtime.acknowledge(binding.content, &next.instance.?, &story, completed.batch);
    next.receipt = completed;
    try validate(&next, binding);
    self.* = next;
    state.progress.story.scenario = story;
}

pub fn queuedPartySelect(self: *const Session, binding: Binding) ?events.Receipt {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    return if (request == .party_selection) request.party_selection else null;
}

pub fn partySelectReservesSlot(self: *const Session, binding: Binding) bool {
    const request = self.pendingPartySelection(binding) orelse return false;
    if (!request.reserve_slot) return false;
    if (request.required_member) |member| return std.mem.indexOfScalar(u8, self.source_party[0..self.active_party_count], member) == null;
    return true;
}

pub fn resumePartySelect(self: *Session, binding: Binding, state: *field.State, completed: events.Receipt) !void {
    try validate(self, binding);
    const request = queuedPartySelect(self, binding) orelse return error.InvalidFieldPartySelectReceipt;
    if (!semanticEqual(request, completed)) return error.InvalidFieldPartySelectReceipt;
    if (partySelectReservesSlot(self, binding) and binding.party.len == 6) return error.FieldEventPartyMismatch;
    var story = state.progress.story.scenario orelse return error.MissingSourceStoryState;
    try self.validateStory(&story);
    var next = self.*;
    try runtime.acknowledge(binding.content, &next.instance.?, &story, request.batch);
    next.receipt = request;
    try validate(&next, binding);
    self.* = next;
    state.progress.story.scenario = story;
}

// A confirmed edit leaves the callback pending; only selector cleanup resumes it.
pub fn updateSelectorParty(self: *Session, binding: Binding, completed: events.Receipt, next_party: []const u8, auxiliary: [6]u8) !void {
    try validate(self, binding);
    const request = queuedPartySelect(self, binding) orelse return error.InvalidFieldPartySelectReceipt;
    if (!semanticEqual(request, completed)) return error.InvalidFieldPartySelectReceipt;
    const previous = binding.party;
    if (next_party.len == previous.len + 1 and next_party.len <= 6 and !partySelectReservesSlot(self, binding)) {
        if (!std.mem.eql(u8, previous, next_party[0..previous.len]) or next_party[previous.len] >= 108 or
            std.mem.indexOfScalar(u8, previous, next_party[previous.len]) != null) return error.FieldEventPartyMismatch;
    } else if (next_party.len + 1 == previous.len and next_party.len != 0) {
        const removed = for (previous, 0..) |id, i| {
            if (i >= next_party.len or id != next_party[i]) break i;
        } else return error.FieldEventPartyMismatch;
        const protected = self.pendingPartySelection(binding).?.required_party orelse &.{};
        if (previous[removed] == 8 or std.mem.indexOfScalar(u8, &auxiliary, previous[removed]) != null or
            std.mem.indexOfScalar(u8, protected, previous[removed]) != null or
            !std.mem.eql(u8, previous[removed + 1 ..], next_party[removed..])) return error.FieldEventPartyMismatch;
    } else return error.FieldEventPartyMismatch;
    var next = self.*;
    next.source_party = @splat(255);
    @memcpy(next.source_party[0..next_party.len], next_party);
    next.active_party_count = @intCast(next_party.len);
    var next_binding = binding;
    next_binding.party = next_party;
    try validate(&next, next_binding);
    self.* = next;
}

pub fn pendingFieldMusic(self: *const Session, binding: Binding) ?runtime.FieldMusic {
    const request = pendingGameplayRequest(self, binding) orelse return null;
    return if (request == .field_music) request.field_music else null;
}

pub fn resumeFieldMusic(self: *Session, binding: Binding, state: *field.State, requested: runtime.FieldMusic) !void {
    try validate(self, binding);
    if (pendingFieldMusic(self, binding) != requested) return error.InvalidFieldMusicReceipt;
    var story = state.progress.story.scenario orelse return error.MissingSourceStoryState;
    try self.validateStory(&story);
    const batch = self.instance.?.pending.?.batch.id;
    try runtime.acknowledge(binding.content, &self.instance.?, &story, batch);
    self.receipt = .{ .content_sha256 = self.instance.?.content_sha256, .program = self.instance.?.program_id, .instance = self.serial, .batch = batch };
    state.progress.story.scenario = story;
    state.music = if (requested == .fade) .stop else requested;
}

pub fn resumeFixedDice(self: *Session, binding: Binding, state: *field.State, completed: events.Receipt) !void {
    try validate(self, binding);
    const request = queuedFixedDice(self, binding) orelse return error.InvalidFieldDiceReceipt;
    if (!semanticEqual(request, completed)) return error.InvalidFieldDiceReceipt;
    var story = state.progress.story.scenario orelse return error.MissingSourceStoryState;
    try self.validateStory(&story);
    try runtime.acknowledge(binding.content, &self.instance.?, &story, request.batch);
    self.receipt = request;
    state.progress.story.scenario = story;
}

pub fn resumeBattle(self: *Session, binding: Binding, state: *field.State, completed: events.BattleRequest, outcome: events.BattleOutcome) !void {
    try validate(self, binding);
    const request = battleRequest(self, binding) orelse return error.InvalidFieldBattleReceipt;
    if (self.pending_battle != null or !semanticEqual(request, completed)) return error.InvalidFieldBattleReceipt;
    var story = state.progress.story.scenario orelse return error.MissingSourceStoryState;
    try self.validateStory(&story);
    const effect = self.instance.?.pendingEffect(binding.content) orelse return error.InvalidFieldBattleReceipt;
    const continuation: ?u16 = switch (outcome) {
        .victory => null,
        .escape => effect.operation.start_battle.escape,
        .defeat => request.defeat_target orelse return error.MissingFieldDefeatContinuation,
    };
    try runtime.acknowledge(binding.content, &self.instance.?, &story, request.receipt.batch);
    if (continuation) |target| {
        try self.instance.?.redirect(binding.content, effect.origin, target);
        self.instance.?.execution.wait = null;
    }
    self.receipt = request.receipt;
    state.progress.story.scenario = story;
}

// The recipient must deduplicate the stable (scene, instance, batch, origin) key.
pub fn acknowledgeAudio(self: *Session, binding: Binding, batch: u64, origin: u16) !void {
    try validate(self, binding);
    const request = self.audio_request orelse return error.MissingFieldAudioRequest;
    if (request.batch != batch or request.origin != origin) return error.InvalidFieldAudioReceipt;
    self.audio_request = null;
}
