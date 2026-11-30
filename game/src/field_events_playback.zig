const std = @import("std");
const field = @import("field");
const events = @import("field_events.zig");
const runtime = @import("event_runtime");
const native = runtime.native;
const handoffs = @import("field_events_playback/handoffs.zig");
const world_commands = @import("field_events_playback/world_commands.zig");

const Session = events.Session;
const Binding = events.Binding;

pub const queuedGameplayRequest = handoffs.queuedGameplayRequest;
pub const queuedBattle = handoffs.queuedBattle;
pub const takeBattle = handoffs.takeBattle;
pub const queuedFixedDice = handoffs.queuedFixedDice;
pub const queuedItemOverload = handoffs.queuedItemOverload;
pub const resumeItemOverload = handoffs.resumeItemOverload;
pub const queuedPartySelect = handoffs.queuedPartySelect;
pub const partySelectReservesSlot = handoffs.partySelectReservesSlot;
pub const resumePartySelect = handoffs.resumePartySelect;
pub const updateSelectorParty = handoffs.updateSelectorParty;
pub const pendingFieldMusic = handoffs.pendingFieldMusic;
pub const resumeFieldMusic = handoffs.resumeFieldMusic;
pub const resumeFixedDice = handoffs.resumeFixedDice;
pub const resumeBattle = handoffs.resumeBattle;
pub const acknowledgeAudio = handoffs.acknowledgeAudio;
pub const apply = world_commands.apply;

const ItemGrant = struct { member: usize, inventory: field.items.Inventory };

fn prepareChestItem(state: field.State, name: []const u8) !?ItemGrant {
    const item_id = std.meta.stringToEnum(field.items.Id, name) orelse return error.UnknownFieldEventItem;
    for (state.progress.party.items(), 0..) |member, index| {
        var inventory = member.inventory;
        if (try inventory.receive(item_id)) return .{ .member = index, .inventory = inventory };
    }
    return null;
}

fn applyStoryEffect(
    operation: native.Operation,
    staged_state: *field.State,
    staged_story: *runtime.StoryState,
    chest_failed_target: *?u16,
    item_grant: *?ItemGrant,
) !void {
    switch (operation) {
        .soul_eater_advance => {
            if (staged_story.soul_eater_spell_slots < 1 or staged_story.soul_eater_spell_slots >= 4) return error.InvalidSoulEaterProgress;
            staged_story.soul_eater_spell_slots += 1;
        },
        .world_mode => |mode| switch (mode) {
            .advance_castle_tier => {
                if (staged_story.castle_tier >= 4) return error.InvalidRecruitmentTier;
                staged_story.castle_tier += 1;
                staged_state.progress.story.recruitment_tier = staged_story.castle_tier;
            },
            .set_travel_mode => |value| staged_story.world_mode = value,
            .set_scenario_bits => |edit| staged_story.scenario[edit.index] |= edit.mask,
            .toggle_scenario_bits => |edit| staged_story.scenario[edit.index] ^= edit.mask,
            .no_change => {},
        },
        .sequence_input => |sequence| try staged_story.advanceSequence(sequence.flag, sequence.parameter, sequence.value),
        .recruit_toggle => |recruit| {
            staged_story.toggleRecruit(recruit.index, (recruit.mask orelse 0) != 0);
            if (recruit.mask == 2) staged_story.recruit_flags[recruit.index] |= 2;
        },
        .recruit_mark_loaded => |index| staged_story.markCharacterLoaded(index),
        .grant_item => |grant| {
            item_grant.* = try prepareChestItem(staged_state.*, grant.item_name);
            if (item_grant.* == null) {
                chest_failed_target.* = grant.failure_target;
            } else if (grant.flag) |flag| {
                try staged_story.apply(flag);
            }
        },
        else => {},
    }
}

pub noinline fn pump(self: *Session, binding: Binding, state: *field.State, story: *runtime.StoryState, input: runtime.Input) !bool {
    const before_pc = self.instance.?.execution.pc;
    var event_input = input;
    event_input.money = state.progress.money;
    event_input.active_party = self.source_party[0..self.active_party_count];
    const program = binding.content.program(self.instance.?.program_id).?;
    if (program.compiled.?.checks_actor_side) {
        const actors = if (self.ordinary_actors) |*live| live else null;
        if (binding.interactionPosition(program.entity, actors)) |actor| {
            event_input.hero_offset_cells_x = field.pixelsToHalfCells(state.x) - field.pixelsToHalfCells(actor.x);
        }
    }
    const stepped = try runtime.step(binding.content, &self.instance.?, story, event_input);
    var staged = self.*;
    const after_pc = if (self.instance.?.pending) |pending| pending.next.pc else self.instance.?.execution.pc;
    const instructions = try program.instructions();
    if (after_pc >= before_pc) for (instructions[before_pc..after_pc]) |instruction| {
        if (instruction.operation == .wait and instruction.operation.wait.release_party_queue) {
            if (self.party_queue != null and self.party_queue.?.active() != 0) return error.FieldPartyQueueBusy;
            staged.party_queue = null;
        }
    };
    if (stepped.batch) |batch| {
        var effects = try batch.operations(program);
        const first = effects.next().?;
        const waits_for_mode = switch (first.operation) {
            .start_battle => |encounter| waits: {
                staged.pending_battle = encounter.id;
                break :waits true;
            },
            .fixed_dice, .party_select, .item_overload => true,
            // Initialization music is applied with the rest of its batch.
            .field_music => program.entry != .initialization,
            else => false,
        };
        if (waits_for_mode) {
            self.* = staged;
            return true;
        }
        effects = try batch.operations(program);
        var staged_state = state.*;
        var staged_story = story.*;
        var chest_failed_target: ?u16 = null;
        var item_grant: ?ItemGrant = null;
        while (effects.next()) |effect| {
            if (!try apply(&staged, binding, effect.operation, effect.origin, &staged_state)) {
                self.blocker = .{ .entity = binding.content.program(self.instance.?.program_id).?.entity, .command = effect.origin };
                return false;
            }
            try applyStoryEffect(effect.operation, &staged_state, &staged_story, &chest_failed_target, &item_grant);
        }
        staged.receipt = .{ .content_sha256 = binding.content.content_sha256, .program = staged.instance.?.program_id, .instance = staged.serial, .batch = batch.id };
        try runtime.acknowledge(binding.content, &staged.instance.?, &staged_story, batch.id);
        if (staged_story.castle_tier != story.castle_tier)
            staged_state.progress.story.recruitment_tier = staged_story.castle_tier;
        if (first.operation == .party_restore) try staged_state.progress.restoreParty(first.operation.party_restore);
        if (first.operation == .inn_stay) {
            // The isolated batch is acknowledged before changing the shared party backing.
            staged.inn_payment_refused = false;
            staged_state.progress.stay(first.operation.inn_stay) catch |err| switch (err) {
                error.InsufficientFunds => staged.inn_payment_refused = true,
                else => return err,
            };
            if (!staged.inn_payment_refused) staged_state.rest_ticks = 60;
        }
        if (chest_failed_target) |target| try staged.instance.?.redirect(binding.content, first.origin, target);
        if (item_grant) |grant| staged_state.progress.party.at(grant.member).inventory = grant.inventory;
        self.* = staged;
        state.* = staged_state;
        story.* = staged_story;
    } else self.* = staged;
    return true;
}
