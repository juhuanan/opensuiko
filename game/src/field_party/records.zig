//! Field party record owner and opcode 0x3c active order.
//! SLUS 0x80017544 copies the persistent records at image 0x33274, stride 0x50.
//! Resource loading is owned by va1_entry; this owner never creates a resource.
const std = @import("std");
const field = @import("field");
const entry = @import("entry.zig");
const Member = field.game_state.Member;
const Item = field.items.Id;

const SeedItem = struct { id: Item, uses: u8 = 0, equipped_slot: ?u8 = null, locked: bool = false };
const Record = struct {
    id: u8,
    name: []const u8,
    display: []const u8,
    hp: u16,
    max_rune_charges: [4]u16 = @splat(0),
    inventory: []const SeedItem,
};

// Named projection checked against the original bytes in the opening record tests.
const records = [_]Record{
    .{ .id = 8, .name = "hero", .display = "Hero", .hp = 17, .inventory = &.{
        .{ .id = .bandanna, .equipped_slot = 1 }, .{ .id = .tunic, .equipped_slot = 2 }, .{ .id = .gloves, .equipped_slot = 4 }, .{ .id = .boots, .equipped_slot = 5 }, .{ .id = .medicine, .uses = 6 },
    } },
    .{ .id = 108, .name = "ted", .display = "Ted", .hp = 18, .inventory = &.{ .{ .id = .robe, .equipped_slot = 2 }, .{ .id = .medicine, .uses = 6 } } },
    .{ .id = 6, .name = "pahn", .display = "Pahn", .hp = 25, .inventory = &.{ .{ .id = .tunic, .equipped_slot = 2 }, .{ .id = .headband, .equipped_slot = 1 }, .{ .id = .gloves, .equipped_slot = 4 } } },
    .{ .id = 1, .name = "cleo", .display = "Cleo", .hp = 20, .max_rune_charges = .{ 1, 0, 0, 0 }, .inventory = &.{ .{ .id = .tunic, .equipped_slot = 2 }, .{ .id = .circlet, .equipped_slot = 4 }, .{ .id = .medicine, .uses = 6 } } },
    .{ .id = 2, .name = "gremio", .display = "Gremio", .hp = 22, .inventory = &.{ .{ .id = .leather_coat, .equipped_slot = 2 }, .{ .id = .cape, .equipped_slot = 4 }, .{ .id = .medicine, .uses = 6 } } },
};
const empty: Member = .{ .id = "", .name = "", .hp = 0, .max_hp = 0, .status = .healthy, .rune_charges = @splat(0), .max_rune_charges = @splat(0) };
fn indexOf(id: u8) !usize {
    for (records, 0..) |r, i| if (r.id == id) return i;
    return error.UnsupportedCharacter;
}
pub fn seedMember(source_id: u8) !Member {
    return initialMember(records[try indexOf(source_id)]);
}

fn initialMember(record: Record) Member {
    var member: Member = .{ .id = record.name, .name = record.display, .hp = record.hp, .max_hp = record.hp, .status = .healthy, .rune_charges = @splat(0), .max_rune_charges = record.max_rune_charges };
    for (record.inventory, 0..) |item, i| {
        member.inventory.slots[i] = .{ .id = item.id, .uses = item.uses, .identified = true };
    }
    return member;
}

pub const State = struct {
    entry: entry.EntryState,
    active: [6]Member,
    detached: [4]?Member,
    order: [6]u8,
    count: u8,
    area_party: ?[6]u8 = null,
    revision: u64 = 0,
    receipt: u64 = 0,
    checkpoint: u64 = 0,
};
/// Source equipment slot 1..5 mapped to the current inventory slot. Only the
/// untouched seed inventory is admitted until an equipment owner tracks edits.
pub const SeedEquipment = struct { inventory_indices: [5]?u8, locked: [5]bool };
pub fn seedEquipment(member: Member, source_id: u8) !SeedEquipment {
    const record = records[try indexOf(source_id)];
    const original = initialMember(record);
    if (!std.mem.eql(u8, member.id, record.name)) return error.InvalidSourceMember;
    if (!entry.same(member.inventory, original.inventory)) return error.UnmodeledInventoryMutation;
    var result: SeedEquipment = .{ .inventory_indices = @splat(null), .locked = @splat(false) };
    for (record.inventory, 0..) |item, i| {
        const slot = item.equipped_slot orelse continue;
        result.inventory_indices[slot - 1] = @intCast(i);
        result.locked[slot - 1] = item.locked;
    }
    return result;
}
pub const Proposal = struct { operand: u8, before: State, after: State };
pub const Owner = struct {
    state: State,
    /// Caller retains Hero's name storage. Entry state must be fully settled.
    pub fn init(hero: Member, loaded: entry.EntryState) !Owner {
        const checked = try entry.Entry.restore(loaded);
        if (loaded.pending != null or (try checked.propose(try std.math.add(u64, loaded.checkpoint, 1))) != null) return error.EntryLoadPending;
        if (!std.mem.eql(u8, hero.id, "hero")) return error.InvalidHero;
        var result: Owner = .{ .state = .{ .entry = loaded, .active = @splat(empty), .detached = @splat(null), .order = loaded.order, .count = 1 } };
        result.state.active[0] = hero;
        for (records[1..], 0..) |record, i| result.state.detached[i] = initialMember(record);
        try result.validate();
        return result;
    }
    pub fn activeMembers(self: *Owner) []Member {
        return self.state.active[0..self.state.count];
    }
    pub fn validate(self: Owner) !void {
        const s = self.state;
        const loaded = try entry.Entry.restore(s.entry);
        if (s.entry.pending != null or (try loaded.propose(try std.math.add(u64, s.entry.checkpoint, 1))) != null or s.count == 0 or s.count > 5 or s.receipt != s.revision or (s.revision == 0) != (s.checkpoint == 0) or s.checkpoint < s.revision) return error.InvalidState;
        if ((s.revision == 0) != (s.area_party == null) or s.revision < s.count - 1) return error.InvalidState;
        var seen: [5]bool = @splat(false);
        for (s.active, 0..) |m, i| {
            if (i >= s.count) {
                if (!entry.same(m, empty)) return error.InvalidState;
                continue;
            }
            const slot = s.order[i];
            if (slot >= 6) return error.InvalidState;
            const id = s.entry.slots[slot];
            const idx = try indexOf(id);
            if (seen[idx] or !std.mem.eql(u8, m.id, records[idx].name) or (idx != 0 and !std.mem.eql(u8, m.name, records[idx].display))) return error.InvalidState;
            seen[idx] = true;
        }
        if (s.order[0] != 0 or !seen[0]) return error.InvalidState;
        for (s.order[s.count..]) |slot| if (slot != 0xfe) return error.InvalidState;
        for (s.detached, 0..) |maybe, i| {
            const idx = i + 1;
            if (maybe) |m| {
                if (seen[idx] or !std.mem.eql(u8, m.id, records[idx].name) or !std.mem.eql(u8, m.name, records[idx].display)) return error.InvalidState;
                // No detached mutation operation is admitted by this bounded owner.
                if (!entry.same(m, initialMember(records[idx]))) return error.InvalidState;
                var one = [_]Member{m};
                try (field.game_state.Progress{ .money = 0, .party = .init(&one) }).validate();
                seen[idx] = true;
            }
        }
        for (seen) |present| if (!present) return error.InvalidState;
        var active = s.active;
        try (field.game_state.Progress{ .money = 0, .party = .init(active[0..s.count]) }).validate();
        if (s.area_party) |area| {
            var expected: [6]u8 = @splat(0xff);
            var i: usize = 0;
            for (s.entry.slots) |id| if (id != 0xff) {
                expected[i] = id;
                i += 1;
            };
            if (!std.mem.eql(u8, &expected, &area)) return error.InvalidState;
        }
    }
    /// Restore rebinds static IDs/names, and Hero's caller-owned live name.
    pub fn restore(saved: State, hero_name: []const u8) !Owner {
        var result: Owner = .{ .state = saved };
        try result.validate();
        if (!std.mem.eql(u8, saved.active[0].name, hero_name)) return error.InvalidHero;
        for (result.state.active[0..result.state.count]) |*m| {
            for (records) |record| if (std.mem.eql(u8, m.id, record.name)) {
                m.id = record.name;
                m.name = if (record.id == 8) hero_name else record.display;
                break;
            };
        }
        for (&result.state.detached, 0..) |*maybe, i| if (maybe.*) |*m| {
            m.id = records[i + 1].name;
            m.name = records[i + 1].display;
        };
        return result;
    }
    fn replay(self: Owner, operand: u8, checkpoint: u64) !State {
        try self.validate();
        if (checkpoint <= self.state.checkpoint) return error.InvalidCheckpoint;
        const idx = try indexOf(operand);
        if (idx == 0) return error.UnsupportedCharacter;
        var next = self.state;
        if (std.mem.indexOfScalar(u8, &next.entry.slots, operand)) |slot| {
            for (next.order[0..next.count]) |active_slot| if (active_slot == slot) return error.UnmodeledNativePartyAppend;
            if (next.count >= 5) return error.UnmodeledNativePartyAppend;
            const member = next.detached[idx - 1] orelse return error.InvalidState;
            next.active[next.count] = member;
            next.detached[idx - 1] = null;
            next.order[next.count] = @intCast(slot);
            next.count += 1;
        }
        var area: [6]u8 = @splat(0xff);
        var count: usize = 0;
        for (next.entry.slots) |id| if (id != 0xff) {
            area[count] = id;
            count += 1;
        };
        next.area_party = area;
        next.revision = try std.math.add(u64, next.revision, 1);
        next.receipt = try std.math.add(u64, next.receipt, 1);
        next.checkpoint = checkpoint;
        return next;
    }
    pub fn proposeAdd(self: Owner, operand: u8, checkpoint: u64) !Proposal {
        return .{ .operand = operand, .before = self.state, .after = try self.replay(operand, checkpoint) };
    }
    pub fn commitAdd(self: *Owner, p: Proposal) !void {
        if (!entry.same(self.state, p.before)) return error.StaleBeforeState;
        const next = try self.replay(p.operand, p.after.checkpoint);
        if (!entry.same(next, p.after)) return error.InvalidProposal;
        self.state = next;
    }
};
