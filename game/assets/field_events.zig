pub const events = @embedFile("events/vb6_room6_field_host.zon");
pub const population = @embedFile("scenes/population/vb6_room6.zon");
pub const party = @embedFile("field_event_party.zon");
pub const queues_zon = @embedFile("field_party_queue.zon");
pub const dialogue = @embedFile("field_dialogue.zon");
pub const graphics = @embedFile("field_party_graphics.zon");
pub const context = @embedFile("vb6_field_context.zon");
pub const vaa_context = @embedFile("vaa_field_context.zon");
pub const vaa_events = @embedFile("events/vaa_audience_choice.zon");
pub const vaa_population = @embedFile("scenes/population/vaa_room2.zon");
pub const vaa_dialogue = @embedFile("vaa_field_dialogue.zon");
pub const ordinary = @embedFile("field_ordinary_actors.zon");
pub const dispatch = @embedFile("scenes/dispatch/vaa_vb6.zon");
pub const vb6_bundle = @embedFile("scenes/events/vb6_room6.zon");
pub fn vb6Predicates(comptime T: type) T {
    return @import("field_predicates.zon");
}
pub const village_initializer = @embedFile("events/vb6_room0_initializer.zon");
pub const village_actors = @embedFile("field_ordinary_actors_vb6_room0.zon");
pub const village_animations = @embedFile("field_ordinary_animations_vb6_room0.zon");
pub const village_initial_ground = @embedFile("field_vb6_room0_initial_ground.zon");
pub const village_dialogue_events = @embedFile("events/vb6_room0_dialogue.zon");
pub const village_dialogue = @embedFile("field_dialogue_vb6_room0.zon");
pub const village_dialogue_actors = @embedFile("field_ordinary_actors_vb6_room0_dialogue.zon");
pub const village_dialogue_context = @embedFile("vb6_room0_dialogue_context.zon");
pub const village_exit_events = @embedFile("events/vb6_room0_world_exit.zon");
pub const village_exit_dialogue = @embedFile("field_dialogue_vb6_room0_world_exit.zon");
pub const village_exit_context = @embedFile("vb6_room0_world_exit_context.zon");
pub const village_population = @embedFile("scenes/population/vb6_room0.zon");
