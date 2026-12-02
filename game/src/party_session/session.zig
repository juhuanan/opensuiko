//! Private preparation state. All identities and catalogue indices are borrowed from
//! the caller's character rules. The host publishes changes after replay.
const std = @import("std");
const validation = @import("validation");
const zon_load = @import("zon_load");
const character = @import("character");
const game_state = @import("game_state");
const recruitment = @import("recruitment");
const items = game_state.items;
const Storage = game_state.storage.Storage;
pub const view = @import("view.zig");
pub const catalogue = @import("catalogue.zig");
pub const story = @import("story.zig");
pub const selector = @import("selector.zig");

pub const max_owned = character.max_owned;
pub const version: u8 = 1;

pub const CharacterExtra = character.CharacterExtra;
pub const Snapshot = struct {
    schema: u8 = version,
    entry_id: []const u8,
    content_id: []const u8,
    receipt: []const u8,
    baseline_revision: u64,
    members: [max_owned]?character.OwnedCharacter = @splat(null),
    eligible: [max_owned]bool = @splat(false),
    active: [6]?[]const u8 = @splat(null),
    forced: [6]?[]const u8 = @splat(null),
    followers: [6]?[]const u8 = @splat(null),
    scene_order: [6]?[]const u8 = @splat(null),
    storage: Storage = .{},
    shared: character.SharedItems = @splat(null),
};

pub const SharedOperation = struct {
    id: []const u8,
    source: []const u8,
    item: []const u8,
    kind: enum { acquire, consume },
    unique: bool = false,
};
pub const SceneOperation = struct {
    id: []const u8,
    source: []const u8,
    scope: enum { durable, area_transient },
    active: [6]?[]const u8,
    forced: [6]?[]const u8 = @splat(null),
    followers: ?[6]?[]const u8 = null,
    eligible: [max_owned]bool = @splat(false),
};
pub const MaasEntry = struct { definition: recruitment.Definition, draws: []const u15, tier: u8, already_recruited: bool, blocked: bool, eligible: bool };
pub const Sources = struct { shared: []const SharedOperation = &.{}, scenes: []const SceneOperation = &.{}, maas: ?MaasEntry = null };
pub const Command = union(enum) {
    recruit_maas: void,
    scene: []const u8,
    weapon_piece: struct { owner: []const u8, slot: usize, target: []const u8, replace: bool = false },
    shared: []const u8,
    select: [6]?[]const u8,
    equip: struct { member: []const u8, slot: character.systems.EquipmentSlot, equipment: ?usize },
    give: struct { from: []const u8, slot: usize, to: []const u8 },
    swap: struct { first: []const u8, first_slot: usize, second: []const u8, second_slot: usize },
    discard: struct { member: []const u8, slot: usize },
    deposit: struct { member: []const u8, slot: usize },
    withdraw: struct { member: []const u8, item: items.Id },
    attach_rune: struct { member: []const u8, owner: []const u8, slot: usize },
    detach_rune: struct { member: []const u8 },
    transfer_rune: struct { from: []const u8, to: []const u8 },
};
pub const max_commands = 128;
pub const Result = struct {
    schema: u8 = version,
    entry_id: []const u8,
    content_id: []const u8,
    receipt: []const u8,
    baseline_revision: u64,
    commands: [max_commands]?Command = @splat(null),
};
pub const RosterTransaction = Result;
pub const InventoryTransaction = Result;

pub const weaponAugment = character.weaponAugment;

pub fn activeExtras(rules: character.Rules, active_members: []const *character.Member, snapshot: Snapshot) ![6]CharacterExtra {
    _ = try Session.init(rules, snapshot, .{});
    var result: [6]CharacterExtra = @splat(.{ .member_id = "" });
    for (snapshot.active, 0..) |active, slot| {
        if (slot >= active_members.len) {
            if (active != null) return error.WorldPartyMismatch;
            continue;
        }
        const id = active orelse return error.WorldPartyMismatch;
        if (!eq(id, active_members[slot].id)) return error.WorldPartyMismatch;
        const index = for (snapshot.members, 0..) |member, i| {
            if (member != null and eq(member.?.owned.member.id, id)) break i;
        } else return error.UnknownMember;
        result[slot] = snapshot.members[index].?.toLegacyExtra();
    }
    return result;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn contains(ids: [6]?[]const u8, id: []const u8) bool {
    for (ids) |candidate| if (candidate) |value| {
        if (eq(value, id)) return true;
    };
    return false;
}
fn validateIds(ids: [6]?[]const u8) !usize {
    var count: usize = 0;
    var ended = false;
    for (ids, 0..) |maybe, i| {
        if (maybe) |id| {
            if (ended or id.len == 0) return error.InvalidIdentityList;
            for (ids[0..i]) |prior| if (prior != null and eq(prior.?, id)) return error.DuplicateMember;
            count += 1;
        } else ended = true;
    }
    return count;
}

pub const Session = struct {
    current: Snapshot,
    rules: character.Rules,
    commands: [max_commands]?Command = @splat(null),
    sources: Sources,

    pub fn init(rules: character.Rules, snapshot: Snapshot, sources: Sources) !Session {
        const self = Session{ .current = snapshot, .rules = rules, .sources = sources };
        try self.validate();
        return self;
    }
    fn findMember(s: *const Snapshot, id: []const u8) !usize {
        for (s.members, 0..) |maybe, i| if (maybe) |member| {
            if (eq(member.owned.member.id, id)) return i;
        };
        return error.UnknownMember;
    }
    fn activeIndex(self: *const Session, id: []const u8) !usize {
        const i = try findMember(&self.current, id);
        if (!contains(self.current.active, id)) return error.MemberNotActive;
        return i;
    }
    pub fn validate(self: *const Session) !void {
        try self.validateSnapshot(&self.current);
    }
    fn validateSnapshot(self: *const Session, s: *const Snapshot) !void {
        if (self.rules.tables == null) return error.SystemsUnavailable;
        if (s.schema != version or s.entry_id.len == 0 or s.content_id.len == 0 or s.receipt.len == 0) return error.InvalidEntry;
        try s.storage.validate();
        var shared_ended = false;
        for (s.shared) |item| {
            if (item) |id| {
                if (shared_ended or id.len == 0) return error.InvalidSharedItems;
            } else shared_ended = true;
        }
        for (self.sources.shared, 0..) |op, i| {
            if (op.id.len == 0 or op.source.len == 0 or op.item.len == 0) return error.InvalidSharedOperation;
            if (validation.containsId(SharedOperation, self.sources.shared[0..i], op.id)) return error.InvalidSharedOperation;
        }

        var ended = false;
        for (s.members, 0..) |maybe, i| {
            if (maybe) |member| {
                if (ended) return error.InvalidRoster;
                try self.rules.validateCharacter(member);
                for (s.members[0..i]) |prior| if (prior != null and eq(prior.?.owned.member.id, member.owned.member.id)) return error.DuplicateMember;
            } else {
                ended = true;
            }
        }
        _ = try validateIds(s.forced);
        _ = try validateIds(s.followers);
        _ = try validateIds(s.scene_order);
        try validateSelection(s, s.active);
        // Followers are scene-only identities and never become roster entries here.
    }
    fn validateSelection(s: *const Snapshot, active: [6]?[]const u8) !void {
        if (try validateIds(active) == 0) return error.InvalidParty;
        for (active) |maybe| if (maybe) |id| {
            const i = try findMember(s, id);
            if (!s.eligible[i]) return error.MemberIneligible;
        };
        for (s.forced) |maybe| if (maybe) |id| {
            _ = try findMember(s, id);
            if (!contains(active, id)) return error.ForcedMemberMissing;
        };
    }
    fn select(self: *Session, active: [6]?[]const u8) !void {
        try validateSelection(&self.current, active);
        self.current.active = active;
    }
    fn equip(self: *Session, id: []const u8, slot: character.systems.EquipmentSlot, equipment: ?usize) !void {
        const i = try self.activeIndex(id);
        var char = self.current.members[i].?;
        if (char.extra.locked_equipment[@backingInt(slot)] and char.owned.loadout.get(slot) != equipment) return error.EquipmentLocked;
        var owned = char.ownedMember();
        try self.rules.equipOwned(&owned, slot, equipment);
        char.updateOwnedMember(owned);
        try self.rules.validateCharacter(char);
        self.current.members[i] = char;
    }
    fn movableInventory(self: *Session, member: usize, slot: usize) !*items.Inventory {
        const char = &self.current.members[member].?;
        const bag = &char.owned.member.inventory;
        if (slot >= bag.count()) return error.InvalidItem;
        if (self.rules.itemEquipped(char.ownedMember(), slot)) return error.EquippedItem;
        return bag;
    }
    fn give(self: *Session, from: []const u8, slot: usize, to: []const u8) !void {
        const a = try self.activeIndex(from);
        const b = try self.activeIndex(to);
        if (a == b) return error.InvalidRecipient;
        const src = try self.movableInventory(a, slot);
        const dst = &self.current.members[b].?.owned.member.inventory;
        const n = dst.count();
        if (n == dst.slots.len) return error.InventoryFull;
        dst.slots[n] = src.slots[slot];
        src.remove(slot);
    }
    fn swapItems(self: *Session, first: []const u8, first_slot: usize, second: []const u8, second_slot: usize) !void {
        const a = try self.activeIndex(first);
        const b = try self.activeIndex(second);
        if (a == b) return error.InvalidRecipient;
        const first_member = &self.current.members[a].?;
        const second_member = &self.current.members[b].?;
        const src = &first_member.owned.member.inventory;
        const dst = &second_member.owned.member.inventory;
        if (first_slot >= src.count() or second_slot >= dst.count()) return error.InvalidItem;
        if (self.rules.itemEquipped(first_member.ownedMember(), first_slot) or self.rules.itemEquipped(second_member.ownedMember(), second_slot)) return error.EquippedItem;
        std.mem.swap(?items.Stack, &src.slots[first_slot], &dst.slots[second_slot]);
    }
    fn discard(self: *Session, id: []const u8, slot: usize) !void {
        const bag = try self.movableInventory(try self.activeIndex(id), slot);
        bag.remove(slot);
    }
    fn deposit(self: *Session, id: []const u8, slot: usize) !void {
        const bag = try self.movableInventory(try self.activeIndex(id), slot);
        try self.current.storage.deposit(bag, slot);
    }
    fn withdraw(self: *Session, id: []const u8, item: items.Id) !void {
        const i = try self.activeIndex(id);
        try self.current.storage.withdraw(&self.current.members[i].?.owned.member.inventory, item);
    }
    // The host supplies the source recruitment definition and the exact draws
    // from its own continuing stream; it owns story/RNG publication atomically.
    fn recruitMaas(self: *Session) !void {
        const entry = self.sources.maas orelse return error.RecruitmentUnavailable;
        if (entry.tier < entry.definition.minimum_tier or entry.already_recruited or entry.blocked) return error.RecruitmentUnavailable;
        if (findMember(&self.current, "maas")) |_| return error.AlreadyOwned else |err| if (err != error.UnknownMember) return err;
        const char = character.OwnedCharacter.fromOwned(try recruitment.prepare(entry.definition, self.rules, entry.draws));
        const i = for (self.current.members, 0..) |member, index| {
            if (member == null) break index;
        } else return error.RosterFull;
        try self.rules.validateCharacter(char);
        self.current.members[i] = char;
        self.current.eligible[i] = entry.eligible;
    }
    fn weaponPiece(self: *Session, owner: []const u8, slot: usize, target: []const u8, replace: bool) !void {
        const from = try self.activeIndex(owner);
        const to = try self.activeIndex(target);
        try self.rules.attachWeaponPiece(&self.current.members[from].?.owned, slot, &self.current.members[to].?.extra, replace);
    }
    fn sceneOperation(self: *Session, id: []const u8) !void {
        var match: ?SceneOperation = null;
        for (self.sources.scenes) |op| if (eq(op.id, id)) {
            if (match != null or op.source.len == 0) return error.InvalidSceneOperation;
            match = op;
        };
        const op = match orelse return error.UnknownSceneOperation;
        var next = self.current;
        switch (op.scope) {
            .area_transient => {
                const requested = try validateIds(op.active);
                const active_count = try validateIds(next.active);
                if (requested == 0 or requested > active_count) return error.InvalidAreaPartyPrefix;
                const previous = if (next.scene_order[0] == null) next.active else next.scene_order;
                var order = op.active;
                var count = requested;
                for (previous) |maybe| if (maybe) |member_id| {
                    if (contains(order, member_id)) continue;
                    if (count == active_count) break;
                    order[count] = member_id;
                    count += 1;
                };
                if (count != active_count) return error.InvalidAreaPartyPrefix;
                next.scene_order = order;
                if (op.followers) |followers| next.followers = followers;
            },
            .durable => {
                next.active = op.active;
                next.forced = op.forced;
                next.eligible = op.eligible;
                if (op.followers) |followers| next.followers = followers;
                next.scene_order = @splat(null);
            },
        }
        try self.validateSnapshot(&next);
        self.current = next;
    }
    fn sharedOperation(self: *Session, id: []const u8) !void {
        const operation = for (self.sources.shared) |op| {
            if (eq(op.id, id)) break op;
        } else return error.UnknownSharedOperation;
        const shared = &self.current.shared;
        var found: ?usize = null;
        var empty: ?usize = null;
        for (shared, 0..) |item, i| {
            if (item) |name| {
                if (found == null and eq(name, operation.item)) found = i;
            } else if (empty == null) {
                empty = i;
            }
        }
        switch (operation.kind) {
            .acquire => {
                if (operation.unique and found != null) return error.AlreadyOwned;
                const i = empty orelse return error.SharedInventoryFull;
                if (operation.item.len == 0) return error.InvalidSharedItems;
                shared[i] = operation.item;
            },
            .consume => {
                const i = found orelse return error.ItemUnavailable;
                std.mem.copyForwards(?[]const u8, shared[i .. shared.len - 1], shared[i + 1 ..]);
                shared[shared.len - 1] = null;
            },
        }
    }
    fn attachmentRune(self: *const Session, target: character.OwnedCharacter, inventory: items.Inventory, slot: usize) !usize {
        try self.rules.checkRuneTarget(target.ownedMember());
        if (target.owned.rune != null) return error.RuneOccupied;
        return self.rules.attachmentRune(target.owned.member.id, inventory, slot);
    }
    fn runeService(self: *Session, member: []const u8, owner: ?[]const u8, slot: usize) !void {
        const target = &self.current.members[try self.activeIndex(member)].?;
        if (owner) |id| {
            const source = &self.current.members[try self.activeIndex(id)].?;
            var next_source = source.*;
            const rune = try self.attachmentRune(target.*, next_source.owned.member.inventory, slot);
            next_source.owned.member.inventory.remove(slot);
            try self.rules.validateCharacter(next_source);
            source.* = next_source;
            target.owned.rune = rune;
        } else {
            var next_target = target.ownedMember();
            try self.rules.checkRuneTarget(next_target);
            try self.rules.detachRune(&next_target);
            try self.rules.validate(next_target);
            target.updateOwnedMember(next_target);
        }
    }
    fn transferRune(self: *Session, from: []const u8, to: []const u8) !void {
        if (eq(from, to)) return error.InvalidRecipient;
        const source = &self.current.members[try self.activeIndex(from)].?;
        const target = &self.current.members[try self.activeIndex(to)].?;
        var next_source = source.ownedMember();
        const appended = next_source.member.inventory.count();
        try self.rules.checkRuneTarget(next_source);
        try self.rules.detachRune(&next_source);
        try self.rules.validate(next_source);
        const rune = try self.attachmentRune(target.*, next_source.member.inventory, appended);
        next_source.member.inventory.remove(appended);
        source.updateOwnedMember(next_source);
        target.owned.rune = rune;
    }
    pub fn execute(self: *Session, command: Command) !void {
        var slot: ?usize = null;
        for (self.commands, 0..) |existing, i| if (existing == null) {
            slot = i;
            break;
        };
        const index = slot orelse return error.TransactionFull;
        switch (command) {
            .shared => |id| try self.sharedOperation(id),
            .scene => |id| try self.sceneOperation(id),
            .recruit_maas => try self.recruitMaas(),
            .weapon_piece => |v| try self.weaponPiece(v.owner, v.slot, v.target, v.replace),
            .select => |ids| try self.select(ids),
            .equip => |v| try self.equip(v.member, v.slot, v.equipment),
            .give => |v| try self.give(v.from, v.slot, v.to),
            .swap => |v| try self.swapItems(v.first, v.first_slot, v.second, v.second_slot),
            .discard => |v| try self.discard(v.member, v.slot),
            .deposit => |v| try self.deposit(v.member, v.slot),
            .withdraw => |v| try self.withdraw(v.member, v.item),
            .attach_rune => |v| try self.runeService(v.member, v.owner, v.slot),
            .detach_rune => |v| try self.runeService(v.member, null, 0),
            .transfer_rune => |v| try self.transferRune(v.from, v.to),
        }
        self.commands[index] = command;
    }
    pub fn result(self: *const Session) Result {
        return .{ .entry_id = self.current.entry_id, .content_id = self.current.content_id, .receipt = self.current.receipt, .baseline_revision = self.current.baseline_revision, .commands = self.commands };
    }
};

/// Replays a bounded command journal against caller-owned canonical state.
/// The host must compare its revision and atomically persist the receipt and
/// replayed state. Never accept a caller-provided after-state as authority.
pub fn replay(rules: character.Rules, baseline: Snapshot, sources: Sources, transaction: Result) !Session {
    if (transaction.schema != version or !eq(baseline.entry_id, transaction.entry_id) or
        !eq(baseline.content_id, transaction.content_id) or
        !eq(baseline.receipt, transaction.receipt) or
        baseline.baseline_revision != transaction.baseline_revision) return error.StaleTransaction;
    var result = try Session.init(rules, baseline, sources);
    var ended = false;
    var applied: usize = 0;
    for (transaction.commands) |maybe| {
        if (maybe) |command| {
            if (ended) return error.InvalidJournal;
            try result.execute(command);
            applied += 1;
        } else ended = true;
    }
    if (applied == 0) return error.EmptyTransaction;
    return result;
}

pub fn decodeResult(allocator: std.mem.Allocator, bytes: []const u8) !zon_load.Parsed(Result) {
    if (bytes.len > 256 * 1024) return error.SaveTooLarge;
    return zon_load.parseWire(Result, allocator, bytes, .{});
}
