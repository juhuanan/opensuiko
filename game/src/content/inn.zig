const std = @import("std");

pub const Rules = struct {
    pub const schema_id = "suikoden-inn/1";
    pub const max_text_bytes = 256;

    schema: []const u8,
    room: []const u8,
    npc: []const u8,
    price_per_member: u16,
    choices: [2][]const u8,
    insufficient_funds: []const u8,

    pub fn validate(self: Rules) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedInnSchema;
        if (self.price_per_member == 0) return error.InvalidInn;
        for ([_][]const u8{ self.room, self.npc, self.choices[0], self.choices[1], self.insufficient_funds }) |value| {
            if (value.len == 0 or value.len > max_text_bytes or std.mem.indexOfScalar(u8, value, 0) != null or !std.unicode.utf8ValidateSlice(value)) return error.InvalidInn;
        }
    }
};
