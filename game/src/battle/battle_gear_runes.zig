const std = @import("std");
const turn = @import("battle_turn");
const field = @import("field");
const battle_systems = @import("battle_systems");
const technique_systems = battle_systems.techniques;
const presentation = @import("battle_presentation.zig");
const systems = @import("battle_rules");
const battle = @import("battle.zig");
const types_mod = @import("battle_types.zig");
const State = battle.State;
const Member = types_mod.Member;
const Frame = types_mod.Frame;
const Input = types_mod.Input;

pub fn headEquipment(self: *const State) [6]?usize {
    var result: [6]?usize = @splat(null);
    for (0..self.partyCount()) |i| result[i] = self.characterAt(i).loadout.head;
    return result;
}
pub fn equip(self: *State, member: usize, item: ?usize) !void {
    try self.equipSlot(member, .head, item);
}
pub fn equipSlot(self: *State, member: usize, slot: systems.EquipmentSlot, item: ?usize) !void {
    const rules = self.content.systems orelse return error.InvalidEquipment;
    if (member >= self.partyCount()) return error.InvalidMember;
    if (item) |id| if (id >= rules.equipment.len or !rules.equipment[id].allows(self.partyProfile(member).id, slot)) return error.InvalidEquipment;
    var owned_member = self.ownedMember(member);
    self.content.characterRules().equip(&owned_member, slot, item);
    self.setOwnedMember(member, owned_member);
}

pub fn refreshMagicCapacity(self: *State, member: usize) void {
    var owned_member = self.ownedMember(member);
    self.content.characterRules().refreshMagic(&owned_member);
    self.setOwnedMember(member, owned_member);
}
pub fn rune(self: *const State, member: usize) ?systems.Rune {
    const rules = self.content.systems orelse return null;
    var result = if (self.characterAt(member).rune) |i| rules.runes[i] else return null;
    if (std.mem.eql(u8, result.id, "soul_eater")) if (self.progress.story.scenario) |story| {
        for (&result.spells, 0..) |*spell, tier| if (tier >= story.soul_eater_spell_slots) {
            spell.* = null;
            result.spell_names[tier] = "";
        };
    };
    return result;
}
pub fn checkRuneAttachment(self: *const State, member: usize, owner: usize, slot: usize) !usize {
    if (member >= self.partyCount() or owner >= self.partyCount()) return error.InvalidRune;
    const rules = self.content.characterRules();
    try rules.checkRuneTarget(self.ownedMember(member));
    if (self.characterAt(member).rune != null) return error.RuneOccupied;
    try self.progress.validate();
    return rules.attachmentRune(self.progress.party.at(member).id, self.progress.party.at(owner).inventory, slot);
}
pub fn attachRune(self: *State, member: usize, owner: usize, slot: usize) !void {
    const index = try self.checkRuneAttachment(member, owner, slot);
    self.characterMut(member).rune = index;
    self.progress.party.at(owner).inventory.remove(slot);
}
pub fn detachRune(self: *State, member: usize) !void {
    if (member >= self.partyCount()) return error.InvalidRune;
    const rules = self.content.characterRules();
    var owned_member = self.ownedMember(member);
    try rules.checkRuneTarget(owned_member);
    try self.progress.validate();
    try rules.detachRune(&owned_member);
    self.setOwnedMember(member, owned_member);
}
pub const SpellMenuEntry = struct {
    rune_id: []const u8,
    rune_name: []const u8,
    slot_tag: []const u8,
    tier: u2,
    name: []const u8,
    spell: ?usize,
};

pub const SpellMenu = struct {
    heading_rune_id: []const u8 = "",
    heading_rune_name: []const u8 = "Rune",
    multi_slot: bool = false,
    items: [12]SpellMenuEntry = undefined,
    len: usize = 0,

    pub fn slice(self: *const SpellMenu) []const SpellMenuEntry {
        return self.items[0..self.len];
    }

    pub fn findSpell(self: *const SpellMenu, spell_idx: usize) ?usize {
        for (self.items[0..self.len], 0..) |entry, i| {
            if (entry.spell != null and entry.spell.? == spell_idx) return i;
        }
        return null;
    }
};

/// Returns the character's primary `.rune` or falls back to any equipped S2 rune
/// slot (`.right_hand`, `.left_hand`, `.head`) so battle & field menus never
/// panic when an S2 fighter holds a rune only in a secondary slot.
pub fn primaryOrSlotRune(self: *const State, member: usize) ?systems.Rune {
    if (member >= self.partyCount()) return null;
    if (self.rune(member)) |owned| return owned;
    const order = [_]@import("character").RuneSlot{ .right_hand, .left_hand, .head };
    for (order) |slot| {
        if (self.runeAtSlot(member, slot)) |owned| return owned;
    }
    return null;
}

/// Builds a unified spell list across primary + S2 3-slot runes (`.right_hand`,
/// `.left_hand`, `.head`). Preserves the exact 4-row S1 layout when only one
/// rune is equipped, and exposes all spells across multiple S2 slots cleanly.
pub fn spellMenu(self: *const State, member: usize) SpellMenu {
    var out: SpellMenu = .{};
    const rules = self.content.systems orelse return out;
    if (member >= self.partyCount()) return out;
    const ch = self.characterAt(member);

    const SlotSource = struct { idx: usize, rune: systems.Rune, tag: []const u8 };
    var sources: [4]SlotSource = undefined;
    var src_len: usize = 0;

    if (ch.rune) |idx| {
        if (self.rune(member)) |r| {
            sources[src_len] = .{ .idx = idx, .rune = r, .tag = "RH" };
            src_len += 1;
        }
    }
    const slot_specs = [_]struct { slot: @import("character").RuneSlot, tag: []const u8 }{
        .{ .slot = .right_hand, .tag = "RH" },
        .{ .slot = .left_hand, .tag = "LH" },
        .{ .slot = .head, .tag = "HD" },
    };
    for (slot_specs) |sp| {
        const idx = ch.rune_slots.slot(sp.slot) orelse continue;
        if (idx >= rules.runes.len) continue;
        var dup = false;
        for (sources[0..src_len]) |existing| {
            if (existing.idx == idx) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        sources[src_len] = .{ .idx = idx, .rune = rules.runes[idx], .tag = sp.tag };
        src_len += 1;
    }
    if (src_len == 0) return out;

    if (src_len == 1) {
        const only = sources[0].rune;
        out.heading_rune_id = only.id;
        out.heading_rune_name = only.name;
        for (only.spell_names, only.spells, 0..) |sname, maybe_sp, tier| {
            out.items[out.len] = .{
                .rune_id = only.id,
                .rune_name = only.name,
                .slot_tag = "",
                .tier = @intCast(tier),
                .name = sname,
                .spell = maybe_sp,
            };
            out.len += 1;
        }
        return out;
    }

    out.multi_slot = true;
    out.heading_rune_id = sources[0].rune.id;
    out.heading_rune_name = "Runes";
    for (sources[0..src_len]) |src| {
        for (src.rune.spell_names, src.rune.spells, 0..) |sname, maybe_sp, tier| {
            if (maybe_sp == null) continue;
            if (out.len >= out.items.len) break;
            out.items[out.len] = .{
                .rune_id = src.rune.id,
                .rune_name = src.rune.name,
                .slot_tag = src.tag,
                .tier = @intCast(tier),
                .name = sname,
                .spell = maybe_sp,
            };
            out.len += 1;
        }
    }
    if (out.len == 0) {
        const first = sources[0].rune;
        for (first.spell_names, first.spells, 0..) |sname, maybe_sp, tier| {
            out.items[out.len] = .{
                .rune_id = first.id,
                .rune_name = first.name,
                .slot_tag = sources[0].tag,
                .tier = @intCast(tier),
                .name = sname,
                .spell = maybe_sp,
            };
            out.len += 1;
        }
    }
    return out;
}

pub fn runeAtSlot(self: *const State, member: usize, slot: @import("character").RuneSlot) ?systems.Rune {
    const rules = self.content.systems orelse return null;
    if (member >= self.partyCount()) return null;
    const idx = self.characterAt(member).rune_slots.slot(slot) orelse return null;
    if (idx >= rules.runes.len) return null;
    return rules.runes[idx];
}

pub fn attachRuneSlot(self: *State, member: usize, slot: @import("character").RuneSlot, rune_index: usize) !void {
    const rules = self.content.systems orelse return error.InvalidRune;
    if (member >= self.partyCount() or rune_index >= rules.runes.len) return error.InvalidRune;
    self.characterMut(member).rune_slots.setSlot(slot, rune_index);
    if (slot == .right_hand and self.characterAt(member).rune == null) {
        self.characterMut(member).rune = rune_index;
    }
}

pub fn detachRuneSlot(self: *State, member: usize, slot: @import("character").RuneSlot) !void {
    if (member >= self.partyCount()) return error.InvalidRune;
    const removed = self.characterAt(member).rune_slots.slot(slot);
    self.characterMut(member).rune_slots.setSlot(slot, null);
    if (removed != null and self.characterAt(member).rune == removed) {
        self.characterMut(member).rune = self.characterAt(member).rune_slots.right_hand orelse
            self.characterAt(member).rune_slots.left_hand orelse
            self.characterAt(member).rune_slots.head;
    }
}

pub fn setS2WeaponRune(self: *State, member: usize, wr: @import("character").S2WeaponRune) void {
    if (member >= self.partyCount()) return;
    const ch = self.characterMut(member);
    if (ch.extra.member_id.len == 0 and wr != .none) {
        ch.extra.member_id = self.progress.party.at(member).id;
    }
    ch.extra.s2_weapon_rune = wr;
}

pub fn hasS2WeaponRune(self: *const State, member: usize, wr: @import("character").S2WeaponRune) bool {
    if (member >= self.partyCount()) return false;
    return self.characterAt(member).extra.s2_weapon_rune == wr;
}

pub fn hasRune(self: *const State, member: usize, id: []const u8) bool {
    if (member >= self.partyCount()) return false;
    if (self.rune(member)) |owned| {
        if (std.mem.eql(u8, owned.id, id)) return true;
    }
    const ch_slots = [_]@import("character").RuneSlot{ .head, .right_hand, .left_hand };
    for (ch_slots) |slot| {
        if (self.runeAtSlot(member, slot)) |owned| {
            if (std.mem.eql(u8, owned.id, id)) return true;
        }
    }
    if (self.characterAt(member).extra.s2_weapon_rune.passiveId()) |pid| {
        if (std.mem.eql(u8, pid, id)) return true;
    }
    return false;
}
pub fn runeHint(self: *const State, member: usize) []const u8 {
    if (self.rune_blocked[member]) return "Runes are blocked by a status condition.";
    if (self.hasRune(member, "double-beat")) return "Passive: follow-up physical attacks.";
    if (self.hasRune(member, "spark")) return "Passive: allies follow an ordinary attack.";
    if (self.hasRune(member, "turtle")) return "Passive: blocks new status changes.";
    if (self.hasRune(member, "phero")) return "Passive: eligible allies may protect you at low HP.";
    if (self.hasRune(member, "hazy")) return "Passive: halves enemy hit chance.";
    if (self.hasRune(member, "killer")) return "Passive: more triple-damage strikes.";
    if (self.hasRune(member, "gale")) return "Passive: doubles base SPD.";
    if (self.hasRune(member, "sunbeam")) return "Passive: restores5 HP each round.";
    if (self.hasRune(member, "fortune")) return "Passive: doubles this member's EXP.";
    if (self.hasRune(member, "prosperity")) return "Passive: doubles battle money.";
    if (self.physicalRune(member) != null) return "Physical technique; recover next turn.";
    if (self.canPhysicalRune(member)) return "Physical technique.";
    if (self.hasRune(member, "boar") or self.hasRune(member, "clone")) return "Physical technique unavailable.";
    const owned = self.rune(member) orelse return "No rune equipped.";
    for (owned.spells) |slot| if (slot != null) return "Spells require a matching usable charge.";
    return "This rune's effect is unavailable.";
}
pub fn spellTier(self: *const State, member: usize, spell: usize) ?u2 {
    if (self.rune(member)) |owned| {
        for (owned.spells, 0..) |slot, tier| if (slot != null and slot.? == spell) return @intCast(tier);
    }
    const ch_slots = [_]@import("character").RuneSlot{ .head, .right_hand, .left_hand };
    for (ch_slots) |rslot| {
        if (self.runeAtSlot(member, rslot)) |owned| {
            for (owned.spells, 0..) |slot, tier| if (slot != null and slot.? == spell) return @intCast(tier);
        }
    }
    return null;
}
pub fn canCast(self: *const State, member: usize, spell: usize) bool {
    const rules = self.content.systems orelse return false;
    if (member >= self.partyCount() or spell >= rules.spells.len) return false;
    switch (self.backend()) {
        .s1_integrated => {},
        .s2_native => switch (rules.spells[spell].kind) {
            .heal, .damage, .revive, .cure => {},
            else => return false,
        },
        .legacy => switch (rules.spells[spell].kind) {
            .source_rule, .damage, .skill_bonus_scale, .defense_bonus_scale, .protection, .sleep => return false,
            else => {},
        },
    }
    const tier = self.spellTier(member, spell) orelse return false;
    return self.canStartAttack(member) and !self.rune_blocked[member] and self.progress.party.at(member).rune_charges[tier] > 0;
}
pub fn physicalRune(self: *const State, member: usize) ?systems.PhysicalRune {
    const owned = self.rune(member) orelse return null;
    return owned.physical;
}
pub fn canPhysicalRune(self: *const State, member: usize) bool {
    if (!self.canStartAttack(member) or self.rune_blocked[member]) return false;
    if (self.unite_actors) |bundle| if (bundle.physicalPacket()) |packet| {
        const technique = technique_systems.physical.techniqueForRune(self.runeByteFor(member) orelse return false) orelse return false;
        for (packet.find(technique).?.members) |id| if (std.mem.eql(u8, id, self.progress.party.at(member).id)) return true;
        return false;
    };
    if (self.partyProfile(member).motion == null and self.partyProfile(member).attack.len == 0) return false;
    if (self.physicalRune(member) != null) return true;
    // Battle techniques add Shrike/Falcon/Trick, which the shared systems catalogue
    // does not list as physical techniques; the source rune byte is the
    // authority once the integration host is attached.
    if (self.backend() == .s1_integrated) {
        const byte = self.runeByteFor(member) orelse return false;
        const technique = technique_systems.physical.techniqueForRune(byte) orelse return false;
        return technique_systems.physical.info(technique).status != .unsupported;
    }
    return false;
}
pub fn canUseRune(self: *const State, member: usize) bool {
    return self.canPhysicalRune(member) or self.hasMagic(member);
}
pub fn hasMagic(self: *const State, member: usize) bool {
    if (self.rune(member)) |owned| {
        for (owned.spells) |slot| if (slot) |spell| if (self.canCast(member, spell)) return true;
    }
    const ch_slots = [_]@import("character").RuneSlot{ .head, .right_hand, .left_hand };
    for (ch_slots) |rslot| {
        if (self.runeAtSlot(member, rslot)) |owned| {
            for (owned.spells) |slot| if (slot) |spell| if (self.canCast(member, spell)) return true;
        }
    }
    return false;
}
pub fn refillMagic(self: *State, member: usize) void {
    var owned_member = self.ownedMember(member);
    self.content.characterRules().refillMagic(&owned_member);
    self.setOwnedMember(member, owned_member);
}
pub fn uniteDefinition(self: *const State, actor: usize) ?systems.Unite {
    const rules = self.content.systems orelse return null;
    const id = self.partyProfile(actor).id;
    for (0..rules.additional_unites.len + 1) |i| {
        const candidate = if (i == 0) rules.unite else rules.additional_unites[i - 1];
        if (std.mem.eql(u8, id, candidate.members[0]) or std.mem.eql(u8, id, candidate.members[1])) return candidate;
    }
    return null;
}
pub fn uniteName(self: *const State, actor: usize) []const u8 {
    if (self.integrationHost()) |host| {
        if (self.uniteBoundaryFor(actor)) |boundary| return host.uniteCatalogue().recordAt(boundary.record_index).?.name;
        for (0..self.enemyCount()) |target| {
            if (self.unitePlan(actor, target)) |result| switch (result) {
                .boundary => |boundary| return host.uniteCatalogue().recordAt(boundary.record_index).?.name,
                .refusal => {},
            };
        }
    }
    return if (self.uniteDefinition(actor)) |definition| definition.name else "Unite";
}

pub fn unitePartner(self: *const State, actor: usize) ?usize {
    const definition = self.uniteDefinition(actor) orelse return null;
    const id = self.partyProfile(actor).id;
    const other = if (std.mem.eql(u8, id, definition.members[0])) definition.members[1] else definition.members[0];
    for (self.progress.party.items(), 0..) |member, i| if (std.mem.eql(u8, member.id, other) and self.canStartAttack(i) and member.status != .poisoned) return i;
    return null;
}
pub fn actionMotion(self: *const State, member: usize) ?presentation.Motion {
    if (self.uniteReturnFor(member) != null) return if (self.uniteTrack(member)) |track| track.motion else null;
    if (member >= self.partyCount()) return if (self.active != null and self.active.?.enemy_special) null else self.enemy(member - self.partyCount()).motion;
    const profile = self.partyProfile(member);
    if (self.activeUniteMember(member)) if (self.uniteTrack(member)) |track| return track.motion;
    return profile.motion;
}
pub fn attackFrames(self: *const State, member: usize) []const Frame {
    const profile = if (member < self.partyCount()) self.partyProfile(member) else self.enemy(member - self.partyCount());
    if (self.uniteReturnFor(member) != null or self.activeUniteMember(member)) if (self.uniteTrack(member)) |track| return track.attack;
    return profile.attack;
}
pub fn canUnite(self: *const State, actor: usize) bool {
    if (self.backend() == .s1_integrated) return self.canUniteIntegrated(actor);
    const partner = self.unitePartner(actor) orelse return false;
    return self.canStartAttack(actor) and self.progress.party.at(actor).status != .poisoned and (self.actions[partner] == null or (self.actions[partner].? == .assist and self.actions[partner].?.assist == actor));
}
pub fn roll(self: *State) u15 {
    if (self.replay_draws) |draws| return draws.next() catch {
        // tickReplay restores the whole update when the supplied draws run out.
        self.replay_exhausted = true;
        return 32767;
    };
    return self.random.random().int(u15);
}
pub fn tickReplay(self: *State, input: Input, draws: *systems.Draws) !void {
    if (self.replay_draws != null or self.partyCount() > 6 or !draws.valid() or input.restart) return error.InvalidBattleReplay;
    const before = self.*;
    const saved_draws = draws.*;
    var members: [6]Member = undefined;
    self.progress.party.copyTo(members[0..self.partyCount()]);
    self.replay_draws = draws;
    self.replay_exhausted = false;
    self.replay_unsupported = null;
    self.tick(input);
    self.replay_draws = null;
    if (self.replay_exhausted or self.replay_unsupported != null) {
        const failure = if (self.replay_exhausted) error.RandomInputExhausted else switch (self.replay_unsupported.?) {
            .missing_protection => error.MissingBattleProtectionData,
            .coordinator_action => error.UnsupportedCoordinatorAction,
            .phero_fallback => error.UnsupportedPheroFallback,
            .enemy_policy => error.UnsupportedWorldEnemyPolicy,
        };
        self.* = before;
        self.progress.party.copyFrom(members[0..self.partyCount()]);
        draws.* = saved_draws;
        return failure;
    }
}
pub fn uniteScreenOffset(self: *const State, member: usize) [2]i8 {
    if (self.unite_vm.pose(member) != null) return self.unite_vm.actors[member].screen_offset;
    const retained = if (self.content.world_art == null and member < self.actor_screen_offsets.len) self.actor_screen_offsets[member] else [2]i8{ 0, 0 };
    if (member >= self.partyCount() or (!self.activeUniteMember(member) and self.uniteReturnFor(member) == null) or self.uniteMemberWaiting(member)) return retained;
    const track = self.uniteTrack(member) orelse return retained;
    const elapsed = self.animationTick(member);
    const target = if (self.uniteReturnFor(member)) |tail| tail.target else self.active.?.target;
    const profile = if (target < self.partyCount()) self.partyProfile(target) else self.enemy(target - self.partyCount());
    const anchor = profile.effect_offset orelse .{ 0, 0 };
    var current: [2]i8 = retained;
    for (track.screen_offsets) |change| {
        if (elapsed < change.start) break;
        const count = @min(change.updates, elapsed - change.start + 1);
        for (0..count) |step| for (0..2) |axis| {
            const destination: i32 = @as(i32, change.value[axis]) + (if (change.target) @as(i32, anchor[axis]) else 0);
            const remaining: i32 = @intCast(change.updates - step);
            current[axis] = @truncate(@as(i32, current[axis]) + @divTrunc(destination - current[axis], remaining));
        };
        if (count < change.updates) break;
    }
    return current;
}
pub fn advanceUniteTrails(self: *State, previous: [6]presentation.ScreenPoint) void {
    for (&self.unite_trails, 0..) |*ring, member| {
        ring.visible = false;
        if (self.unite_vm.ownsActor(member)) {
            if (self.unite_vm.actors[member].blue_trail) |trail| {
                ring.* = .{ .next = trail.next, .initialized = true, .visible = trail.visible };
                for (&ring.points, trail.points) |*point, captured| point.* = .{ .x = captured[0], .y = captured[1], .depth = trail.depth };
            } else ring.initialized = false;
            continue;
        }
        if (member >= self.partyCount() or !self.activeUniteMember(member) or self.uniteMemberWaiting(member)) {
            ring.initialized = false;
            continue;
        }
        const track = self.uniteTrack(member) orelse continue;
        const trail = track.trail orelse continue;
        const elapsed = self.animationTick(member);
        if (elapsed == trail.start) {
            ring.* = .{ .points = @splat(previous[member]), .initialized = true };
        } else if (elapsed > trail.start and elapsed < trail.stop and ring.initialized) {
            ring.points[ring.next] = previous[member];
            ring.next +%= 1;
            ring.visible = true;
        } else if (elapsed < trail.start or elapsed > trail.stop) ring.initialized = false;
    }
}
pub fn enemySourceSlot(self: *const State, index: usize) usize {
    return if (self.content.encounters[self.encounter].source_slots) |slots| slots[index] else index;
}
pub fn firstLiving(self: *const State, party: bool) ?usize {
    const start: usize = if (party) 0 else self.partyCount();
    const end = if (party) self.partyCount() else self.partyCount() + self.enemyCount();
    for (start..end) |index| if (self.participates(index)) return index;
    return null;
}
