const std = @import("std");
pub const zon = @import("inn_zon").data;
pub const Rules = @import("inn_content").Rules;

pub fn embedded() Rules {
    return zon;
}
