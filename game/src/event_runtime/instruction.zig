//! Validated event operations. Serialized commands retain their original shape for asset and save compatibility.
const std = @import("std");
const coordinates = @import("route_coordinates");
const runtime = @import("../event_runtime.zig");
const vm = @import("vm.zig");
const Id = []const u8;

pub const Instruction = struct {
    operation: Operation,
    requires: ?runtime.Wait,
    wait_after: ?runtime.Wait,
    gate: enum { none, alignment, mode, room_transition },
    isolated: bool,
    ends_stream: bool,

    // Call only after validating the whole content graph.
    pub fn lower(command: runtime.Command) Instruction {
        return .{
            .operation = lowerOperation(command),
            .requires = command.requires,
            .wait_after = command.wait,
            .gate = switch (command.kind) {
                .align_hero => .alignment,
                .battle, .fixed_dice, .party_select => .mode,
                .room_transition => .room_transition,
                else => .none,
            },
            .isolated = vm.isIsolatedEffect(command.kind) and !command.togglesInitializerStoryBit(),
            .ends_stream = vm.endsEvent(command.kind),
        };
    }

    pub fn hostEffect(self: Instruction) bool {
        return switch (self.operation) {
            .wait, .jump, .branch_choice, .branch_wheel, .branch_party, .branch_party_full, .branch_party_size, .branch_story_mask, .branch_recruit_dead, .branch_actor_side, .branch_funds, .branch_castle_tier, .label, .continue_tick, .yield_tick => false,
            else => true,
        };
    }

    pub fn storyWrite(self: Instruction) ?runtime.StoryWrite {
        return switch (self.operation) {
            .story_or => |flag| .{ .flag = flag },
            .story_andnot => |flag| .{ .flag = flag, .clear = true },
            else => null,
        };
    }

    pub fn branches(self: Instruction) bool {
        return switch (self.operation) {
            .jump, .branch_wheel, .branch_choice, .branch_party, .branch_party_full, .branch_party_size, .branch_story_mask, .branch_recruit_dead, .branch_actor_side, .branch_funds, .branch_castle_tier => true,
            else => false,
        };
    }

    pub fn allowsBranch(self: Instruction, index: u16, target: u16) bool {
        return switch (self.operation) {
            .jump => |destination| destination == target,
            .branch_wheel => |targets| std.mem.indexOfScalar(u16, &targets, target) != null,
            .branch_choice => |choices| target == index + 1 or switch (choices) {
                .confirmed => |destination| destination == target,
                .options => |targets| std.mem.indexOfScalar(u16, targets, target) != null,
            },
            .branch_funds => |branch| branch.insufficient == target or branch.sufficient == target,
            .branch_party => |branch| branch.absent == target or branch.present == target,
            inline .branch_party_full, .branch_party_size => |targets| std.mem.indexOfScalar(u16, &targets, target) != null,
            .branch_story_mask => |branch| std.mem.indexOfScalar(u16, &branch.targets, target) != null,
            .branch_recruit_dead => |branch| branch.living == target or branch.dead == target,
            .branch_actor_side => |branch| std.mem.indexOfScalar(u16, &branch.targets, target) != null,
            .branch_castle_tier => |tiers| std.mem.indexOfScalar(u16, &tiers.targets, target) != null,
            .start_battle => |battle| battle.escape == target or (battle.defeat == .branch and battle.defeat.branch == target),
            .grant_item => |grant| grant.failure_target == target,
            .inventory_edit => |edit| edit.inventory.failure_target == target,
            .shared_inventory_edit => |edit| edit.failure_target == target,
            else => false,
        };
    }

    pub fn waitsBefore(self: Instruction) ?runtime.Wait {
        return if (self.operation == .wait) self.operation.wait.condition else null;
    }
};

/// Native operations produced once by content admission.
pub const Operation = union(enum) {
    align_hero: Point,
    place_hero: Point,
    set_hero_display: Point,
    actor_transition: ActorTransition,
    move_actor: Id,
    queue_draw_record: DrawRecord,
    next_variant: Id,
    previous_variant: Id,
    wait_variant: Id,
    set_variant: ActorVariant,
    actor_motion: ActorMotion,
    actor_x: ActorValue,
    actor_y: ActorValue,
    place_actor: ActorPlacement,
    release_actor: Id,
    create_double: CreateDouble,
    spawn_actor: Id,
    free_double,
    follow_character: Id,
    descriptor_flags: DescriptorFlags,
    descriptor_display: DescriptorDisplay,
    spatial_object_probe,
    source_move_batch: MovementGroup,
    source_release_descriptor,
    source_hero_transition: u2,
    source_hero_alignment: Point,
    hide_hero,
    open_box: OpenBox,
    open_fixed_box: FixedBox,
    speaker: Speaker,
    show_dialogue: ShowText,
    close_box: u8,
    choice: Choice,
    dialogue_cleanup,
    queue_glyphs_a,
    queue_glyphs_b,
    start_or_wait_dialogue: DialogueStart,
    native_slot_prefix,
    source_spawn_text,
    source_close_keep_image,
    camera_push: runtime.camera_push.Request,
    set_camera: Point,
    pan: Pan,
    rune_grant: RuneGrant,
    inventory_edit: MemberInventoryEdit,
    shared_inventory_edit: runtime.InventoryEdit,
    grant_item: ChestGrant,
    item_overload: Id,
    warehouse_deposit: Id,
    money_edit: MoneyEdit,
    party_join: JoinParty,
    party_load: Id,
    advance_character: AdvanceCharacter,
    party_gain_experience,
    party_lose_experience,
    party_leave: LeaveParty,
    party_restore: bool,
    party_dismiss,
    request_area_party_prefix: Id,
    source_party_add,
    recruit_toggle: Recruitment,
    recruit_mark_loaded: u8,
    party_select: SelectParty,
    enter_room: RoomEntry,
    enter_world: WorldEntry,
    auto_route: ?u8,
    start_battle: Battle,
    story_or: runtime.Flag,
    story_andnot: runtime.Flag,
    room_flag_clear: RoomFlagClear,
    world_mode: WorldMode,
    soul_eater_advance,
    sequence_input: SequenceInput,
    branch_castle_tier: struct { first_tier: u8, targets: [3]u16 },
    branch_funds: struct { amount: u32, insufficient: u16, sufficient: u16 },
    branch_party: PartyBranch,
    branch_party_full: [2]u16,
    branch_party_size: [4]u16,
    branch_story_mask: struct { index: u8, mask: u8, targets: [2]u16 },
    branch_recruit_dead: struct { member: u8, living: u16, dead: u16 },
    branch_actor_side: struct { side: runtime.HorizontalSide, targets: [2]u16 },
    cue: u16,
    play_sound: u16,
    field_music: runtime.FieldMusic,
    source_area_command,
    wait: WaitFor,
    delay: u16,
    source_timer: u16,
    jump: u16,
    branch_choice: ChoiceTargets,
    branch_wheel: [7]u16,
    label,
    continue_tick,
    yield_tick,
    end_stream,
    field_effect: FieldEffect,
    fade_out,
    fade_in,
    show_prop: u6,
    tile_variant: TileVariant,
    scenery: SceneryMutation,
    area_action: AreaAction,
    inn_stay: u16,
    open_service: OpenService,
    special_checkpoint: Checkpoint,
    fixed_dice,
    wheel_spin,
    wheel: WheelAction,
    /// VA1 opcode 0x3A releases the selected descriptor. The script can select it again.
    release_actor_descriptor: Id,
};

pub const WaitFor = struct { condition: runtime.Wait, release_party_queue: bool = false };

pub const Point = struct { x: i32, y: i32 };
pub const ActorTransition = struct { actor: Id, transition: u2, if_actor_constructed: ?bool };
pub const DrawRecord = struct { selector: u8, glyph_bytes: Id, countdown: u8, flags: u8 };
pub const ActorVariant = struct { actor: Id, variant: u8 };
pub const ActorValue = struct { actor: Id, value: u8 };
pub const ActorMotion = struct { actor: Id, value: u8, if_actor_constructed: ?bool };
pub const ActorPlacement = struct { actor: Id, x: ?i32, y: ?i32, if_actor_constructed: ?bool };
pub const CreateDouble = struct { actor: Id, character: Id, x: i32, y: i32 };
pub const DescriptorFlags = struct { selector: u8, parameter: u8, mask: u8 };
pub const DescriptorDisplay = struct {
    slot: u8,
    edit: union(enum) { auto_animate: u8, x_cells: u8, y_cells: u8 },
    room2_setup: bool,
};
pub const OpenBox = struct { box: u8, actor: ?Id, layout: ?u8 };
pub const FixedBox = struct { box: u8, x: i32, y: i32, width: u8, height: u8 };
pub const Speaker = struct { box: u8, image: u8, name: Id };
pub const ShowText = struct { box: u8, text: Id, speaker_slot: ?u8 };
pub const Choice = struct { box: u8, options: u8 };
pub const DialogueStart = struct { box: u8, code: u8 };
pub const Pan = struct { dx: i32, dy: i32, updates: u16 };
pub const RuneGrant = struct { character: Id, rune: Id };
pub const MemberInventoryEdit = struct { character: Id, inventory: runtime.InventoryEdit };
pub const ChestGrant = struct { item_name: Id, failure_target: u16, flag: ?runtime.Flag };
pub const JoinParty = struct { character: Id, level_advances: ?u8 };
pub const AdvanceCharacter = struct { character: Id, level_advances: u8, add_hero_level: ?bool };
pub const Recruitment = struct { index: u8, mask: ?u8 };
pub const RoomEntry = struct { destination: Id, x: i32, y: i32, arrival_facing: ?runtime.Direction, source_arrival: bool, world_point: ?u8, world_entry: ?Id };
pub const AreaAction = union(enum) {
    room_flag: struct { index: u8, bits: u8 },
    auxiliary_party: struct { add: bool, character: u8 },
    unsupported,
};
pub const RoomFlagClear = struct { index: u8, mask: u8 };
pub const SequenceInput = struct { flag: runtime.Flag, parameter: u8, value: u8 };
pub const FieldEffect = struct { effect: runtime.FieldEffect, x: i32, y: i32 };

pub const WheelAction = union(enum) { restore, turn: u8, align_center };
pub const SceneryMutation = union(enum) { stage: u16, restore: u16, append: u16 };
pub const MovementGroup = enum { approach, depart, finish };
pub const ChoiceTargets = union(enum) { confirmed: u16, options: []const u16 };
pub const PartyBranch = struct { member: u8, absent: u16, present: u16 };
pub const CombatLaunch = union(enum) { battle: Id, duel: Id, war: Id, ending };
pub const Battle = struct {
    id: Id,
    launch: CombatLaunch,
    escape: ?u16,
    defeat: union(enum) { stay, branch: u16, end_run },
};
pub const WorldEntry = union(enum) {
    return_to_entry,
    current_region: coordinates.FieldPixel,
    destination: struct { room: Id, spawn: coordinates.FieldPixel },
};
pub const MoneyEdit = union(enum) { add: u32, subtract: u32, heal_party, unsupported };
pub const TileVariant = struct {
    slot: u5,
    change: union(enum) { increment, decrement, keep, set: u8 },
};
pub const LeaveParty = struct { character: Id, allow_absent: bool };
pub const SelectParty = struct { reserve_slot: bool, required_party: ?Id, required_member: ?u8 };
pub const WorldMode = union(enum) {
    advance_castle_tier,
    set_travel_mode: u8,
    set_scenario_bits: struct { index: u8, mask: u8 },
    toggle_scenario_bits: struct { index: u8, mask: u8 },
    no_change,
};
pub const OpenService = struct { facility: runtime.FieldService, id: u8, shop_items: ?[]const Id };
pub const Checkpoint = struct { selector: u8, code: u8 };

fn lowerCombatLaunch(id: Id) CombatLaunch {
    if (std.mem.startsWith(u8, id, "duel:")) return .{ .duel = id["duel:".len..] };
    if (std.mem.startsWith(u8, id, "war:")) return .{ .war = id["war:".len..] };
    if (std.mem.startsWith(u8, id, "ending:")) return .ending;
    return .{ .battle = id };
}

fn lowerOperation(command: runtime.Command) Operation {
    return switch (command.kind) {
        .align_hero => .{ .align_hero = .{ .x = command.x.?, .y = command.y.? } },
        .place_hero => .{ .place_hero = .{ .x = command.x.?, .y = command.y.? } },
        .set_hero_display => .{ .set_hero_display = .{ .x = command.x.?, .y = command.y.? } },
        .actor_transition => .{ .actor_transition = .{ .actor = command.actor.?, .transition = command.transition.?, .if_actor_constructed = command.if_actor_constructed } },
        .queue_track => .{ .move_actor = command.track.? },
        .queue_draw_record => .{ .queue_draw_record = .{ .selector = command.selector.?, .glyph_bytes = command.glyph_bytes.?, .countdown = command.countdown.?, .flags = command.flags.? } },
        .next_variant => .{ .next_variant = command.actor.? },
        .previous_variant => .{ .previous_variant = command.actor.? },
        .wait_variant => .{ .wait_variant = command.actor.? },
        .set_variant => .{ .set_variant = .{ .actor = command.actor.?, .variant = command.variant.? } },
        .actor_motion => .{ .actor_motion = .{ .actor = command.actor.?, .value = command.value.?, .if_actor_constructed = command.if_actor_constructed } },
        .actor_x => .{ .actor_x = .{ .actor = command.actor.?, .value = command.value.? } },
        .actor_y => .{ .actor_y = .{ .actor = command.actor.?, .value = command.value.? } },
        .place_actor => .{ .place_actor = .{ .actor = command.actor.?, .x = command.x, .y = command.y, .if_actor_constructed = command.if_actor_constructed } },
        .release_actor => .{ .release_actor = command.actor.? },
        .release_actor_descriptor => .{ .release_actor_descriptor = command.actor.? },
        .create_double => .{ .create_double = .{ .actor = command.actor.?, .character = command.character.?, .x = command.x.?, .y = command.y.? } },
        .spawn_actor => .{ .spawn_actor = command.actor.? },
        .free_double => .free_double,
        .follow_character => .{ .follow_character = command.character.? },
        .descriptor_flags => .{ .descriptor_flags = .{ .selector = command.selector.?, .parameter = command.parameter.?, .mask = command.mask.? } },
        .descriptor_display => .{ .descriptor_display = .{
            .slot = command.selector.?,
            .edit = switch (command.parameter.?) {
                0 => .{ .auto_animate = command.value.? },
                1 => .{ .x_cells = command.value.? },
                2 => .{ .y_cells = command.value.? },
                else => unreachable,
            },
            .room2_setup = (command.source_offset == 0x3d174 and command.parameter == 1 and command.value == 0x23) or
                (command.source_offset == 0x3d178 and command.parameter == 2 and command.value == 0x10),
        } },
        .spatial_object_probe => .spatial_object_probe,
        .source_move_batch => .{ .source_move_batch = switch (command.source_offset.?) {
            0x3d17c => .approach,
            0x3d181 => .depart,
            0x3d19f => .finish,
            else => unreachable,
        } },
        .source_release_descriptor => .source_release_descriptor,
        .source_hero_transition => .{ .source_hero_transition = ([_]u2{ 1, 3, 0, 2 })[command.transition.?] },
        .source_hero_alignment => .{ .source_hero_alignment = .{ .x = command.x.?, .y = command.y.? } },
        .hide_hero => .hide_hero,
        .open_box => .{ .open_box = .{ .box = command.box.?, .actor = command.actor, .layout = command.layout } },
        .open_fixed_box => .{ .open_fixed_box = .{ .box = command.box.?, .x = command.x.?, .y = command.y.?, .width = command.width.?, .height = command.height.? } },
        .speaker => .{ .speaker = .{ .box = command.box.?, .image = command.image.?, .name = command.name.? } },
        .text => .{ .show_dialogue = .{ .box = command.box.?, .text = command.text.?, .speaker_slot = command.speaker_slot } },
        .close_box => .{ .close_box = command.box.? },
        .choice => .{ .choice = .{ .box = command.box.?, .options = command.options.? } },
        .dialogue_cleanup => .dialogue_cleanup,
        .queue_glyphs_a => .queue_glyphs_a,
        .queue_glyphs_b => .queue_glyphs_b,
        .start_or_wait_dialogue => .{ .start_or_wait_dialogue = .{ .box = command.box.?, .code = command.code.? } },
        .native_slot_prefix => .native_slot_prefix,
        .source_spawn_text => .source_spawn_text,
        .source_close_keep_image => .source_close_keep_image,
        .camera_push => .{ .camera_push = command.push.? },
        .set_camera => .{ .set_camera = .{ .x = command.x.?, .y = command.y.? } },
        .pan => .{ .pan = .{ .dx = command.dx.?, .dy = command.dy.?, .updates = command.updates.? } },
        .rune_grant => .{ .rune_grant = .{ .character = command.character.?, .rune = command.rune.? } },
        .inventory_edit => .{ .inventory_edit = .{ .character = command.character.?, .inventory = command.inventory.? } },
        .shared_inventory_edit => .{ .shared_inventory_edit = command.inventory.? },
        .chest_grant => .{ .grant_item = .{ .item_name = command.item_name.?, .failure_target = command.failure_target.?, .flag = command.flag } },
        .item_overload => .{ .item_overload = command.item_name.? },
        .warehouse_deposit => .{ .warehouse_deposit = command.character.? },
        .money_edit => .{ .money_edit = switch (command.parameter.?) {
            0, 3 => .{ .add = command.amount.? },
            1 => .{ .subtract = command.amount.? },
            2 => .heal_party,
            else => .unsupported,
        } },
        .party_join => .{ .party_join = .{ .character = command.character.?, .level_advances = command.level_advances } },
        .party_load => .{ .party_load = command.character.? },
        .advance_character => .{ .advance_character = .{ .character = command.character.?, .level_advances = command.level_advances.?, .add_hero_level = command.add_hero_level } },
        .party_gain_experience => .party_gain_experience,
        .party_lose_experience => .party_lose_experience,
        .party_leave => .{ .party_leave = .{ .character = command.character.?, .allow_absent = command.value == 1 } },
        .party_restore => .{ .party_restore = command.hp_only },
        .party_dismiss => .party_dismiss,
        .request_area_party_prefix => .{ .request_area_party_prefix = command.requested_prefix.? },
        .source_party_add => .source_party_add,
        .recruit_toggle => .{ .recruit_toggle = .{ .index = command.index.?, .mask = command.mask } },
        .recruit_mark_loaded => .{ .recruit_mark_loaded = command.index.? },
        .party_select => .{ .party_select = .{ .reserve_slot = command.parameter == 5, .required_party = command.required_party, .required_member = command.index } },
        .room_transition => .{ .enter_room = .{ .destination = command.destination.?, .x = command.x.?, .y = command.y.?, .arrival_facing = command.arrival_facing, .source_arrival = command.source_arrival, .world_point = command.world_point, .world_entry = command.world_entry } },
        .world_transition => blk: {
            if (command.return_to_entry) break :blk .{ .enter_world = .return_to_entry };
            const source: coordinates.HalfCell = .{ .x = command.x.?, .y = command.y.? };
            const spawn = source.toPixels();
            break :blk .{ .enter_world = if (command.retain_world_region)
                .{ .current_region = spawn }
            else
                .{ .destination = .{ .room = command.destination.?, .spawn = spawn } } };
        },
        .auto_route => .{ .auto_route = if (command.value.? == 255) null else command.value.? },
        .battle => .{ .start_battle = .{ .id = command.battle.?, .launch = lowerCombatLaunch(command.battle.?), .escape = command.escape_target, .defeat = if (command.defeat_target) |target| .{ .branch = target } else if (command.defeat_ends_run) .end_run else .stay } },
        .story_or => .{ .story_or = command.flag.? },
        .story_andnot => .{ .story_andnot = command.flag.? },
        .room_flag_clear => .{ .room_flag_clear = .{ .index = command.index.?, .mask = command.mask.? } },
        .world_mode => .{ .world_mode = switch (command.code.?) {
            0 => .{ .toggle_scenario_bits = .{ .index = 38, .mask = 1 } },
            2 => .advance_castle_tier,
            0x0b...0x0d => .{ .set_travel_mode = command.code.? - 0x0b },
            0x14 => .{ .set_scenario_bits = .{ .index = 38, .mask = 8 } },
            0x18 => .{ .toggle_scenario_bits = .{ .index = 38, .mask = 0x80 } },
            0x19 => .{ .toggle_scenario_bits = .{ .index = 43, .mask = 0x40 } },
            0x1b => .{ .toggle_scenario_bits = .{ .index = 44, .mask = 4 } },
            else => .no_change,
        } },
        .soul_eater_advance => .soul_eater_advance,
        .sequence_input => .{ .sequence_input = .{ .flag = command.flag.?, .parameter = command.parameter.?, .value = command.value.? } },
        .branch_funds => .{ .branch_funds = .{ .amount = command.amount.?, .insufficient = command.targets.?[0], .sufficient = command.targets.?[1] } },
        .branch_party_full => .{ .branch_party_full = command.targets.?[0..2].* },
        .branch_party_size => .{ .branch_party_size = command.targets.?[0..4].* },
        .branch_story_mask => .{ .branch_story_mask = .{ .index = command.flag.?.scenarioIndex().?, .mask = command.flag.?.mask, .targets = command.targets.?[0..2].* } },
        .branch_recruit_dead => .{ .branch_recruit_dead = .{ .member = command.index.?, .living = command.targets.?[0], .dead = command.targets.?[1] } },
        .branch_actor_side => .{ .branch_actor_side = .{ .side = command.side.?, .targets = command.targets.?[0..2].* } },
        .branch_castle_tier => .{ .branch_castle_tier = .{ .first_tier = command.parameter orelse 2, .targets = command.targets.?[0..3].* } },
        .branch_party => .{ .branch_party = .{ .member = command.index.?, .absent = command.targets.?[0], .present = command.targets.?[1] } },
        .cue => .{ .cue = command.cue.? },
        .play_sound => .{ .play_sound = command.cue.? },
        .field_music => .{ .field_music = command.music.? },
        .source_area_command => .source_area_command,
        .wait_for_accept => .{ .wait = .{ .condition = .{ .kind = .accept, .id = "accept" } } },
        .wait_tracks => .{ .wait = .{ .condition = .{ .kind = .tracks, .id = "tracks" } } },
        .wait_field_effect => .{ .wait = .{ .condition = .{ .kind = .field_effect, .id = "field_effect" } } },
        .wait_boxes, .wait_event_flags_low2 => .{ .wait = .{ .condition = .{ .kind = .event_flags_low2, .id = "dialogue_flags" } } },
        .wait_text_queue_empty => .{ .wait = .{ .condition = .{ .kind = .text_queue, .id = "text_queue" } } },
        .wait_text_queue_drain_and_release => .{ .wait = .{ .condition = .{ .kind = .text_queue, .id = "text_queue" }, .release_party_queue = true } },
        .delay => .{ .delay = command.updates.? },
        .source_timer => .{ .source_timer = command.updates.? },
        .jump => .{ .jump = command.target.? },
        .branch_choice => .{ .branch_choice = if (command.targets) |targets| .{ .options = targets } else .{ .confirmed = command.target.? } },
        .branch_wheel => .{ .branch_wheel = command.targets.?[0..7].* },
        .label => .label,
        .continue_tick => .continue_tick,
        .yield_tick => .yield_tick,
        .end_stream => .end_stream,
        .field_effect => .{ .field_effect = .{ .effect = command.effect.?, .x = command.x.?, .y = command.y.? } },
        .fade_out => .fade_out,
        .fade_in => .fade_in,
        .show_prop => .{ .show_prop = command.prop.? },
        .tile_variant => .{ .tile_variant = .{ .slot = @truncate(command.index.?), .change = switch (command.parameter.?) {
            0 => .increment,
            1 => .decrement,
            2 => .keep,
            3 => .{ .set = command.value orelse 0 },
            else => unreachable,
        } } },
        .scenery_stage => .{ .scenery = .{ .stage = command.scenery_object.? } },
        .scenery_restore => .{ .scenery = .{ .restore = command.scenery_object.? } },
        .scenery_append => .{ .scenery = .{ .append = command.scenery_object.? } },
        .area_action => .{ .area_action = switch (command.area.?.kind) {
            .room_flag => .{ .room_flag = .{ .index = command.area.?.id, .bits = command.area.?.bits } },
            .auxiliary_party_add, .auxiliary_party_remove => .{ .auxiliary_party = .{
                .add = command.area.?.kind == .auxiliary_party_add,
                .character = command.area.?.character,
            } },
            else => .unsupported,
        } },
        .inn_stay => .{ .inn_stay = @intCast(command.amount.?) },
        .service => .{ .open_service = .{ .facility = command.fieldService().?, .id = command.index orelse 0, .shop_items = command.shop_items } },
        .special_checkpoint => .{ .special_checkpoint = .{ .selector = command.selector.?, .code = command.code orelse 0 } },
        .fixed_dice => .fixed_dice,
        .wheel_spin => .wheel_spin,
        .wheel_restore => .{ .wheel = .restore },
        .wheel_turn => .{ .wheel = .{ .turn = @intCast(command.updates.?) } },
        .wheel_align => .{ .wheel = .align_center },
    };
}
