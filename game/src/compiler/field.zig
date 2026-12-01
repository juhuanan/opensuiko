//! Native field-event packet compiler -- P3 semantic lowering.
//!
//! Qualified static conversations, service rooms, coordinate-triggered
//! doorways and local transitions are compiled from the disc plus decoded art
//! metadata and the shared item ledger. The compiler emits population packets, EventIR
//! programs, dialogue anchors, actor-art
//! references and all canonical content identities. Actor atlas rectangles
//! remain P4 output and are consumed as decoded metadata here.
//!
//! `make test-native-content` verifies the pinned compiled field packet.

const types_mod = @import("field/types.zig");
const common_mod = @import("field/common.zig");
const story_scenes_mod = @import("field/story_scenes.zig");
const wheel_mod = @import("field/wheel.zig");
const room_compile_mod = @import("field/room_compile.zig");

// Public field-compiler API
pub const Error = types_mod.Error;
pub const discoveredChest = common_mod.discoveredChest;
pub const discoveredMoneyChest = common_mod.discoveredMoneyChest;
pub const acquisitionTokens = common_mod.acquisitionTokens;
pub const hasToranIntruderMedia = story_scenes_mod.hasToranIntruderMedia;
pub const WheelMedia = wheel_mod.WheelMedia;
pub const loadWheelMedia = wheel_mod.loadWheelMedia;
pub const Packet = types_mod.Packet;
pub const RoomStorage = types_mod.RoomStorage;
pub const compile = room_compile_mod.compile;

test {
    _ = @import("field/tests.zig");
    _ = types_mod;
    _ = common_mod;
    _ = @import("field/exits.zig");
    _ = @import("field/initializers.zig");
    _ = story_scenes_mod;
    _ = wheel_mod;
    _ = @import("field/graph_lower.zig");
    _ = @import("field/room_qualify.zig");
    _ = room_compile_mod;
}
