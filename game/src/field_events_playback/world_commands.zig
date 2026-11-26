const std = @import("std");
const field = @import("field");
const events = @import("../field_events.zig");
const runtime = @import("event_runtime");
const motion = @import("opening_audience");
const native = runtime.native;
const state_mod = @import("../field_events_state.zig");
const actor_commands = @import("actor_commands.zig");
const dialogue_commands = @import("dialogue_commands.zig");

const Session = events.Session;
const Binding = events.Binding;

fn applyCameraPush(self: *Session, binding: Binding, request: runtime.camera_push.Request, origin: u16) !bool {
    if (!binding.content.hasCameraPush() or !binding.scripted_motion or !self.selected_program or !self.initialization_done or binding.room_package == null)
        return false;
    if (self.camera_push != null or self.alignment != null or self.activeTracks() != 0 or
        (self.scripted_camera != null and self.scripted_camera.?.pan != null)) return error.FieldEventBusy;
    const start: motion.Point = .{ .x = self.hero.x, .y = self.hero.y };
    self.camera_push = .{ .command = origin, .start = start, .model = try runtime.camera_push.State.begin(request, &self.hero) };
    return true;
}

fn applyWheel(self: *Session, binding: Binding, action: native.WheelAction, state: *field.State) !bool {
    if (!binding.content.hasWheelMotion() or !self.initialization_done or binding.room_package == null) return false;
    if (state.wheel_state == null and action == .turn) state.wheel_state = .{};
    const wheel = if (state.wheel_state) |*present| present else return error.MissingWheelState;
    if (wheel.clock.phase != null) return error.WheelStillActive;
    switch (action) {
        .restore => wheel.clock.restore(),
        .turn => |duration| {
            wheel.clock.turnFor(duration);
            wheel.sample = .{};
        },
        .align_center => wheel.clock.alignToCenter(),
    }
    return true;
}

fn applyFieldEffect(self: *Session, binding: Binding, operation: runtime.FieldEffectOperation) !bool {
    if (!self.initialization_done or binding.room_package == null or !binding.content.hasFieldEffects()) return false;
    if (self.field_effect) |effect| if (effect.model.clock.callback != null) return error.FieldEffectStillActive;
    self.field_effect = .{
        .command = operation.origin,
        .position = .{ .x = operation.x, .y = operation.y },
        .model = field.area_effect.Effect.init(operation.effect),
    };
    return true;
}

fn applyPlaceHero(self: *Session, binding: Binding, point: native.Point, state: *field.State) !bool {
    const package = binding.room_package orelse return false;
    const x = point.x;
    const y = point.y;
    const scenery = if (state.room_scenery) |*value| value else null;
    if (!package.rooms[state.room].canStandWithScenery(scenery, x, y)) return error.InvalidFieldEventTransition;
    self.hero = .{ .x = x, .y = y, .speed = self.hero.speed };
    state.x = x;
    state.y = y;
    state.destination = .{ .x = x, .y = y };
    return true;
}

fn applyPan(self: *Session, binding: Binding, pan: native.Pan) !bool {
    if (!binding.scripted_motion or !self.selected_program) return false;
    var camera: state_mod.ScriptedCamera = self.scripted_camera orelse .{};
    camera.pan = .{ .dx = pan.dx, .dy = pan.dy, .remaining = pan.updates };
    try camera.validate();
    self.scripted_camera = camera;
    return true;
}

fn applyCue(self: *Session, binding: Binding, cue: u16, origin: u16) bool {
    const access = binding.audio orelse return false;
    const previous = access.initial_cached_command orelse return false;
    if (!self.selected_program or !std.mem.eql(u8, self.instance.?.program_id, "vaa_room2_audience") or origin != 28 or cue != 0x422 or access.identity.len != 64 or !std.mem.eql(u8, access.audience_path, "audience.wav") or self.audio_cached_command != null or self.audio_request != null) return false;
    self.audio_identity = access.identity;
    self.audio_cached_command = 0x422;
    self.area_command = 0x422;
    if (previous != 0x422) self.audio_request = .{ .batch = self.instance.?.pending.?.batch.id, .command = 0x422, .origin = origin, .track = .audience };
    self.schema = "suikoden-field-event/14";
    return true;
}

fn applyAreaAction(binding: Binding, action: native.AreaAction, state: *field.State) !bool {
    if (binding.room_package == null) return false;
    switch (action) {
        .room_flag => |flag| try state.local_flags.orByte(flag.index, flag.bits),
        .auxiliary_party => |edit| {
            var auxiliary = state.auxiliary_party orelse return error.MissingAuxiliaryPartyState;
            field.editAuxiliaryParty(&auxiliary, edit.add, edit.character);
            state.auxiliary_party = auxiliary;
        },
        .unsupported => return false,
    }
    return true;
}

fn enterRoom(self: *Session, binding: Binding, transition: runtime.RoomTransition, state: *field.State) !bool {
    const package = binding.room_package orelse return false;
    const room = package.roomIndex(transition.destination) orelse return error.UnknownEventRoom;
    const spawn: field.Point = .{ .x = transition.x, .y = transition.y };
    if (!package.rooms[room].contains(spawn.x, spawn.y) or
        (!transition.source_arrival and !package.rooms[room].canStand(spawn.x, spawn.y))) return error.InvalidFieldEventTransition;
    if (transition.world_entry == .named) {
        const entry_id = transition.world_entry.named;
        const entry = package.world_entries[package.worldEntryIndex(entry_id) orelse return error.MissingWorldEntry];
        if (!std.mem.eql(u8, entry.area, package.rooms[room].source_area orelse "")) return error.InvalidFieldEventTransition;
    }
    state.enterRoom(room, spawn);
    switch (transition.world_entry) {
        .named => |entry_id| state.setWorldEntry(package, entry_id),
        .point => |point| state.reconcileWorldEntry(package, point),
        .reconcile => state.reconcileWorldEntry(package, null),
    }
    self.field_effect = null;
    if (transition.facing) |facing| state.facing = events.fieldDirection(facing);
    return true;
}

fn enterWorld(self: *Session, binding: Binding, transition: runtime.WorldTransition, state: *field.State) !bool {
    const package = binding.room_package orelse return false;
    const target: struct { room: []const u8, spawn: field.Point } = switch (transition) {
        .destination => |destination| .{
            .room = destination.room,
            .spawn = (field.HalfCell{ .x = destination.cell.x, .y = destination.cell.y }).toPixels(),
        },
        .retained_region => |cell| blk: {
            const context = state.world_context orelse return error.MissingWorldRegion;
            const spawn = (field.HalfCell{ .x = cell.x, .y = cell.y }).toPixels();
            break :blk .{ .room = package.rooms[context.room].id, .spawn = spawn };
        },
        .return_to_entry => blk: {
            state.reconcileWorldEntry(package, null);
            const entry = state.worldEntry(package) orelse return error.MissingWorldEntry;
            break :blk .{ .room = entry.world_room, .spawn = .{ .x = entry.return_x, .y = entry.return_y } };
        },
    };
    const room = package.roomIndex(target.room) orelse return error.UnknownEventRoom;
    if (!package.rooms[room].contains(target.spawn.x, target.spawn.y)) return error.InvalidFieldEventTransition;
    state.enterRoom(room, target.spawn);
    self.field_effect = null;
    state.reconcileWorldEntry(package, null);
    state.crossed_world_exit = true;
    return true;
}

fn applyMoneyEdit(binding: Binding, operation: native.MoneyEdit, state: *field.State) bool {
    if (!binding.content.isCampaign()) return false;
    switch (operation) {
        .add => |amount| {
            // Known source divergence: field opcode 0x4C operation 3 uses an
            // uncapped 32-bit add; this runtime retains the established
            // max_money clamp. Compiler packet parity does not remove it.
            const sum = @as(u64, state.progress.money) + @as(u64, amount);
            state.progress.money = @intCast(@min(sum, field.game_state.max_money));
        },
        1 => state.progress.money -|= amt,
        2 => {
            for (state.progress.party.items()) |member| {
                member.hp = member.max_hp;
                member.status = .healthy;
                member.balloons = 0;
            }
        },
        .unsupported => return false,
    }
    return true;
}

fn applyTileVariant(binding: Binding, operation: native.TileVariant, state: *field.State) bool {
    if (!binding.content.isCampaign()) return false;
    const variant = &state.tile_variants[operation.slot];
    switch (operation.change) {
        .increment => variant.* +%= 1,
        .decrement => variant.* -%= 1,
        .keep => {},
        .set => |value| variant.* = value,
    }
    return true;
}

pub noinline fn apply(self: *Session, binding: Binding, operation: native.Operation, origin: u16, state: *field.State) !bool {
    switch (operation) {
        .hide_hero => return binding.content.hasHeroVisibility() and self.initialization_done and !self.hero.moving(),
        .align_hero => |point| self.alignment = try motion.Alignment.start(self.hero.x, self.hero.y, point.x, point.y),
        .place_hero => |point| return applyPlaceHero(self, binding, point, state),
        .spawn_actor => |id| return actor_commands.applySpawnActor(self, binding, id),
        .release_actor => |id| return actor_commands.applyReleaseActor(self, binding, id),
        .place_actor => |placement| return actor_commands.applyPlaceActor(self, binding, placement),
        .move_actor_axis => |move| return actor_commands.applyActorAxis(self, binding, move),
        .actor_transition => |facing| return actor_commands.applyActorTransition(self, binding, facing),
        .move_actor => |track| return actor_commands.queueMovement(self, binding, track),
        .source_move_batch => |group| return actor_commands.applySourceMoveBatch(self, group, origin),
        .descriptor_display => |edit| return actor_commands.applyDescriptorDisplay(self, binding, edit, origin),
        .spatial_object_probe => return actor_commands.applySpatialObjectProbe(self, binding),
        .descriptor_flags => return actor_commands.applyDescriptorFlags(self, binding, origin),
        .queue_glyphs_a => return actor_commands.applyQueueGlyphs(self, binding, true),
        .queue_glyphs_b => return actor_commands.applyQueueGlyphs(self, binding, false),
        .open_fixed_box => |box| return dialogue_commands.applyOpenFixedBox(self, binding, box),
        .open_box => |box| return dialogue_commands.applyOpenBox(self, binding, box, origin),
        .close_box => |slot| return dialogue_commands.applyCloseBox(self, slot),
        .start_or_wait_dialogue, .speaker => return dialogue_commands.applyDialoguePrefix(self, binding, origin),
        .show_dialogue => |line| return dialogue_commands.show(self, binding, line),
        .choice => |choice| return dialogue_commands.applyChoice(self, choice.box),
        .camera_push => |request| return applyCameraPush(self, binding, request, origin),
        .set_camera => |point| {
            if (!binding.content.hasFadeIn() or !self.initialization_done) return false;
            self.scripted_camera = .{ .scroll = .{ .x = point.x, .y = point.y }, .absolute = true };
        },
        .pan => |pan| return applyPan(self, binding, pan),
        .field_music => |music| {
            if (self.instance == null or binding.content.program(self.instance.?.program_id).?.entry != .initialization or music != .headquarters) return false;
            state.music = .headquarters;
        },
        .cue => |cue| return applyCue(self, binding, cue, origin),
        .play_sound => |cue| {
            if (binding.room_package == null) return false;
            self.sound_effect = cue;
        },
        .source_area_command => return false,
        .field_effect => |effect| return applyFieldEffect(self, binding, effect),
        .show_prop => |prop| {
            if (!binding.content.hasProps() or binding.room_package == null) return false;
            state.shown_props |= @as(u64, 1) << prop;
        },
        .scenery => |mutation| {
            if (!binding.content.hasSceneryMutations() or !self.initialization_done) return false;
            const package = binding.room_package orelse return false;
            try package.rooms[state.room].mutateScenery(&state.room_scenery, mutation);
        },
        .area_action => |action| return applyAreaAction(binding, action, state),
        .fade_in => {
            if (!self.initialization_done or !binding.content.hasFadeIn()) return false;
            try self.fade_state.requestIn();
            if (self.hero_descriptor_state) |*retained| retained.tint_word = 0x80;
        },
        .fade_out => {
            if (!self.initialization_done) return false;
            try self.fade_state.request();
        },
        .tile_variant => |variant| return applyTileVariant(binding, variant, state),
        .enter_room => |entry| return enterRoom(self, binding, entry, state),
        .enter_world => |destination| return enterWorld(self, binding, destination, state),
        .auto_route => |route| {
            if (!binding.content.isCampaign()) return false;
            state.auto_route_id = route;
        },
        .money_edit => |edit| return applyMoneyEdit(binding, edit, state),
        .grant_item => {}, // The pump commits staged inventory and story writes together.
        .request_area_party_prefix => |prefix| return actor_commands.applyRequestAreaPartyPrefix(self, prefix),
        .party_restore, .recruit_toggle, .recruit_mark_loaded => {},
        .room_flag_clear => |flag| {
            if (binding.room_package == null or flag.index >= state.local_flags.values.len) return false;
            state.local_flags.values[flag.index] &= ~flag.mask;
        },
        .world_mode, .soul_eater_advance, .story_or, .story_andnot, .sequence_input => {},
        .wheel => |action| return applyWheel(self, binding, action, state),
        .open_service => |request| {
            if (!binding.content.isCampaign()) return false;
            state.pending_service = .{ .kind = request.facility, .id = request.id, .shop_items = request.shop_items };
        },
        .special_checkpoint => |checkpoint| {
            if (!binding.content.isCampaign()) return false;
            state.pending_checkpoint = .{ .selector = checkpoint.selector, .code = checkpoint.code };
        },
        .inn_stay => {},
        .delay, .source_timer => |duration| {
            if (duration == 0 or self.delay_remaining != 0) return false;
            self.delay_remaining = duration;
        },
        .end_stream => if (self.field_effect) |effect| {
            // Effects finish within their event stream.
            if (effect.model.clock.callback != null) return error.FieldEffectStillActive;
        },
        else => return false,
    }
    return true;
}
