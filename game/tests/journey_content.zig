//! Journey package loading and integration tests.

comptime {
    _ = @import("journey_content_battles.zig");
    _ = @import("journey_content_dialogue.zig");
    _ = @import("journey_content_field.zig");
    _ = @import("journey_content_loading.zig");
    _ = @import("journey_content_modes.zig");
}
