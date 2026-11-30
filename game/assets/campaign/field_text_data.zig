//! Byte-pinned witnesses for the reference-only field text adapter.
pub const destination = struct {
    pub const json = @embedFile("opening/palace_routes/destination.json");
    pub const asset_sha256 = "11d7ba29dd38acd4b768e09fe6bacdc2d0d94c38c062d2503cbe4d14a7238042";
};

pub const native_slots = struct {
    pub const slots_json = @embedFile("opening/first_town/native_slots.json");
    pub const slots_sha256 = "581f051751065fe61a5512f18fc32c9a8a005638cbe5f4707d1b3472c3e0a6a0";
};
