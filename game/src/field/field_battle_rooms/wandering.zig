const field = @import("field");
const ordinary = @import("field_actors");
const motion = @import("field_motion");
const events = @import("../field_events.zig");
const population = @import("scene_population");

const Ground = struct {
    room: field.Room,
    scenery: ?*const field.scenery.State,
    hero: field.Point,
    collision: ?events.ResidentCollision,
    facts: population.Facts,
    during_event: bool = false,

    fn init(binding: events.Binding, room: field.Room, world: *const field.State) Ground {
        return .{
            .room = room,
            .scenery = if (world.room_scenery) |*scenery| scenery else null,
            .hero = if (world.remaining > 0) world.destination else .{ .x = world.x, .y = world.y },
            .collision = binding.resident_collision,
            .facts = .{ .story = if (world.progress.story.scenario) |*story| story else &.{}, .party = binding.party, .active_party_count = @intCast(binding.party.len), .room_flags = &world.local_flags.values },
        };
    }

    fn layerOf(self: Ground, slot: *const ordinary.Slot) u8 {
        if (slot.ground_layer) |layer| return layer;
        const model = self.room.scenery_model orelse return 0;
        const body = slot.avatar.?.motion;
        return model.startingLayer(self.scenery, body.x, body.y);
    }

    fn occupied(self: Ground, actors: ?*const ordinary.State, x: i32, y: i32, mover: ?usize, above_ground: bool) bool {
        if (self.collision) |rules| {
            if (rules.fixedAt(x, y, self.facts)) return true;
            if (!rules.live_actors) return false;
        }
        if (mover != null and @abs(self.hero.x - x) <= 8 and @abs(self.hero.y - y) <= 8) return true;
        const state = actors orelse return false;
        for (state.slots[0..state.count], 0..) |entry, i| {
            if (i == mover) continue;
            const slot = entry orelse continue;
            if (slot.occupies(x, y) and (!above_ground or self.layerOf(&slot) != 0)) return true;
        }
        return false;
    }

    fn attempt(self: Ground, actors: *ordinary.State, resident: ordinary.Definition, animation: motion.Animation, direction: u2) bool {
        const slot = &actors.slots[resident.slot].?;
        const avatar = &slot.avatar.?;
        if (slot.resting) {
            avatar.sprite = motion.SpriteAnimation.start(animation.clips[direction]);
            slot.resting = false;
        }
        ordinary.selectAvatar(avatar, animation, direction, false, null);
        avatar.pose = null;
        var delta = ordinary.wanderDelta(direction);
        const target_x = avatar.motion.x + delta.x;
        const target_y = avatar.motion.y + delta.y;
        const layer = self.layerOf(slot);
        var ground: field.scenery.Query = .{};
        var blocked = false;
        if (self.room.scenery_model) |model| {
            ground = model.stepQuery(self.scenery, target_x, target_y, layer) orelse probe: {
                if (!self.during_event) return false;
                blocked = true;
                break :probe model.query(self.scenery, @divExact(target_x, 8), @divExact(target_y, 8), layer);
            };
        } else blocked = !self.room.canStand(target_x, target_y);
        blocked = blocked or self.occupied(actors, target_x, target_y, resident.slot, layer != 0 and ground.support != null);
        if (self.during_event) {
            // An event-owned step uses one half-cell. The support probe still
            // looks two half-cells ahead and reports a hit after moving.
            delta.x = @divExact(delta.x, 2);
            delta.y = @divExact(delta.y, 2);
            if (!self.room.contains(avatar.motion.x + delta.x, avatar.motion.y + delta.y)) return false;
        } else if (blocked) return false;
        if (self.room.scenery_model) |model| slot.ground_layer = model.supportAfter(self.scenery, .{ .layer = layer }, ground).layer;
        avatar.motion.x += delta.x;
        avatar.motion.y += delta.y;
        avatar.motion.offset_x = @intCast(-delta.x);
        avatar.motion.offset_y = @intCast(-delta.y);
        if (actors.settled_positions == null) actors.settled_positions = @splat(null);
        actors.settled_positions.?[resident.slot] = .{ .actor = resident.slot, .x = avatar.motion.x, .y = avatar.motion.y };
        return !blocked;
    }
};

pub fn blocksHero(binding: events.Binding, actors: ?*const ordinary.State, room: field.Room, world: *const field.State, x: i32, y: i32) bool {
    if (binding.resident_collision == null) {
        const state = actors orelse return false;
        return state.occupiedByResident(binding.ordinary.?, x, y, null, true);
    }
    const ground = Ground.init(binding, room, world);
    const above = if (room.scenery_model) |model| blk: {
        const layer = world.ground_layer orelse model.startingLayer(ground.scenery, world.x, world.y);
        break :blk layer != 0 and model.query(ground.scenery, @divFloor(x, 8), @divFloor(y, 8), layer).support != null;
    } else false;
    return ground.occupied(actors, x, y, null, above);
}

// The short actor in a proximity encounter can run while a field event owns
// input. Ordinary residents only choose a new step during free exploration.
fn proximity(ground: Ground, actors: *ordinary.State, resident: ordinary.Definition, animation: motion.Animation, random: anytype) void {
    const slot = &actors.slots[resident.slot].?;
    const avatar = &slot.avatar.?;
    const facing: u2 = @intCast(avatar.variant);
    if (@abs(ground.hero.x - avatar.motion.x) < 40 and @abs(ground.hero.y - avatar.motion.y) < 40) {
        avatar.motion.speed = 2;
        if (!ground.attempt(actors, resident, animation, facing))
            _ = ground.attempt(actors, resident, animation, facing +% 1);
    } else if (actors.proximity_pause != 0) {
        actors.proximity_pause -= 1;
    } else if ((random.int(u15) / 127) % 150 == 0) {
        avatar.motion.speed = 1;
        const direction: u2 = if ((random.int(u15) / 127) % 3 == 0) facing else @truncate(random.int(u15) / 127);
        _ = ground.attempt(actors, resident, animation, direction);
    } else if (!slot.resting and (random.int(u15) / 127) % 3 == 0) {
        if ((random.int(u15) / 255) & 1 == 0) slot.resting = true else actors.proximity_pause = 120;
    }
}

pub fn eventDecisions(actors: *ordinary.State, binding: events.Binding, room: field.Room, world: *const field.State, hero: field.Point, random: anytype) void {
    const packet = binding.ordinary orelse return;
    var ground = Ground.init(binding, room, world);
    ground.during_event = true;
    ground.hero = hero;
    for (packet.actors) |resident| {
        if (resident.wandering != .proximity) continue;
        const slot = actors.slots[resident.slot].?;
        if (slot.phase == .active and slot.avatar != null and !ordinary.isParked(slot.avatar.?.motion) and !slot.avatar.?.motion.moving())
            proximity(ground, actors, resident, binding.animations[resident.slot], random);
    }
}

pub fn tick(actors: *ordinary.State, binding: events.Binding, room: field.Room, world: *const field.State, camera: field.CameraOffset, random: anytype) void {
    const packet = binding.ordinary.?;
    const ground = Ground.init(binding, room, world);
    const scroll: motion.Point = .{ .x = @intFromFloat(-camera.x), .y = @intFromFloat(-camera.y) };
    for (packet.actors) |resident| {
        if (resident.wandering == null and !resident.auto_animate) continue;
        const slot = &actors.slots[resident.slot].?;
        if (slot.phase != .active) continue;
        const avatar = if (slot.avatar) |*value| value else continue;
        if (ordinary.isParked(avatar.motion)) continue;
        const animation = binding.animations[resident.slot];
        if (resident.wandering) |mode| if (!avatar.motion.moving()) {
            if (slot.ground_layer == null) slot.ground_layer = ground.layerOf(slot);
            if (mode == .proximity) {
                proximity(ground, actors, resident, animation, random);
            } else if (ordinary.wanderDirection(random, @intCast(avatar.variant))) |choice| {
                const direction = ordinary.boundedDirection(choice, avatar.motion, resident, room.width, room.height);
                _ = ground.attempt(actors, resident, animation, direction);
            }
        };
        avatar.fieldTickAnimation(animation, false, .{ .camera = scroll, .allow_player_animation = false, .hero_speed = 2 });
    }
}
