//! Opening-specific evidence inputs and checkpoint conformance.
const field_party = @import("field_party");
pub const sources = field_party.sources;
pub const entry = field_party.entry;
pub const field_records = field_party.records;
pub const ted_party_add = field_party.ted_party_add;
pub const entry_resource_json = @import("opening_assets").party_setup.entry.json;
pub const ted_party_checkpoint = @import("ted_party_checkpoint.zig");
