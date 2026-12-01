//! Byte-pinned witnesses for the reference-only field text adapter.
pub const destination = struct {
    pub const zon = @embedFile("opening/palace_routes/destination.zon");
    pub const asset_sha256 = "a1ffa5f23652413d1c87a66d79d677f93d677e839544c8d1663d58ce2bf83d0a";
};

pub const native_slots = struct {
    pub const slots_zon = @embedFile("opening/first_town/native_slots.zon");
    pub const slots_sha256 = "a30a7c43728a807916fdecc8f8a1ddb924d080a5017c6c8eb948cd2c0ac6e022";
};
