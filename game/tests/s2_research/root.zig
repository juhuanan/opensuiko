//! Isolated Suikoden II resident-battle research harnesses.
//! Not called by the live `suikoden-journey` runtime; kept for verification tests.
pub const resident_list = @import("s2_resident_list.zig");
pub const contact = @import("s2_contact_actor.zig");
pub const ko_playback = @import("s2_knockout_playback.zig");
