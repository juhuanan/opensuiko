//! Battle reward readiness, money/experience awards and drop placement.
const State = @import("battle.zig").State;
const std = @import("std");
const field = @import("field");

pub fn rewardReady(state: *const State) bool {
    return state.dropped_item == null or state.drop_received or state.loot_declined;
}

pub fn commitRewards(state: *State) void {
    if (state.rewards_committed) return;
    state.rewards_committed = true;
    state.reward_levels = state.activeCharacters().levels;
    if (state.content.encounters[state.encounter].reward_policy == .none) return;
    state.reward_money = 0;
    for (0..state.enemyCount()) |index| state.reward_money +|= state.enemy(index).money;
    for (0..state.partyCount()) |member| if (state.hasRune(member, "prosperity")) {
        state.reward_money *|= 2;
    };
    const previous_money = state.progress.money;
    state.progress.money = @intCast(@min(field.game_state.max_money, @as(u64, state.progress.money) + state.reward_money));
    state.reward_received = state.progress.money - previous_money;
    for (0..state.partyCount()) |index| {
        if (!state.participates(index)) continue;
        const award = experienceAward(state, index);
        state.award_exp[index] = award;
        state.characterMut(index).experience +|= award;
        if (state.content.systems != null) state.applyExperience(index);
    }
    for (0..state.enemyCount()) |i| {
        if (state.dropped_item != null) break;
        if (state.enemy(i).drops) |drops| {
            const candidate = drops[state.roll() % 3];
            if (candidate.item) |id| if (state.roll() % 100 < candidate.rate) {
                state.dropped_item = .{ .id = id, .uses = candidate.uses, .identified = candidate.identified };
            };
        }
    }
    if (state.dropped_item != null or state.reward_drop) {
        if (state.dropped_item == null) state.dropped_item = .{ .id = .medicine, .uses = state.rules.medicine.uses };
        for (state.progress.party.items(), 0..) |member, recipient| {
            const count = member.inventory.count();
            if (count == 9) continue;
            member.inventory.slots[count] = state.dropped_item.?;
            state.drop_received = true;
            state.loot_recipient = recipient;
            break;
        }
    }
}

pub fn experienceAward(state: *const State, index: usize) u32 {
    if (state.content.encounters[state.encounter].reward_policy == .none) return 0;
    const rules = state.content.systems orelse return state.content.encounters[state.encounter].experience_per_member;
    if (!state.participates(index)) return 0;
    var award: u32 = 0;
    for (0..state.enemyCount()) |enemy_index| {
        const difference = std.math.clamp(@as(i32, state.enemy(enemy_index).level) - state.characterAt(index).level, -14, 15);
        award +|= rules.experience[@intCast(difference + 14)];
    }
    return @max(5, award / @as(u32, @intCast(state.partyCount()))) * @as(u32, if (state.hasRune(index, "fortune")) 2 else 1);
}

pub fn applyExperience(self: *State, index: usize) void {
    // Bounded: a legitimate award can cross several levels, but a corrupt
    // counter must not spin the reward commit.  99 is the source cap.
    var levels: u8 = 0;
    while (self.characterMut(index).experience >= 1000 and self.characterAt(index).level < 99 and levels < 99) : (levels += 1) {
        self.characterMut(index).experience -= 1000;
        var randoms: [7]u15 = undefined;
        for (&randoms) |*value| value.* = self.roll();
        self.levelUp(index, randoms);
    }
    if (self.characterAt(index).level == 99) self.characterMut(index).experience = 0 else if (self.characterMut(index).experience >= 1000) self.characterMut(index).experience = 999;
}
pub fn sceneExperience(self: *State, gain: bool) !void {
    if (self.content.systems == null) return error.MissingGrowthRules;
    for (0..self.partyCount()) |index| if (self.characterMut(index).experience >= 1000) return error.InvalidExperience;
    for (0..self.partyCount()) |index| {
        if (!gain) {
            self.characterMut(index).experience -|= 10;
            continue;
        }
        self.characterMut(index).experience += 10;
        if (self.characterAt(index).experience < 1000) continue;
        self.characterMut(index).experience %= 1000;
        // The event wraps EXP at the cap without consuming growth draws.
        if (self.characterAt(index).level == 99) continue;
        var randoms: [7]u15 = undefined;
        for (&randoms) |*value| value.* = self.roll();
        self.levelUp(index, randoms);
    }
}
pub fn levelUp(self: *State, index: usize, randoms: [7]u15) void {
    var member = self.ownedMember(index);
    self.content.characterRules().levelUp(&member, randoms);
    self.setOwnedMember(index, member);
}
