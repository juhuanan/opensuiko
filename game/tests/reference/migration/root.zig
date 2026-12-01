//! Reference model for historical campaign saves, content rebinding and backup recovery.

const std = @import("std");

pub const ids = @import("ids.zig");
pub const budget = @import("budget.zig");
pub const content = @import("content.zig");
pub const schema = @import("schema.zig");
pub const legacy = @import("legacy.zig");
pub const codec = @import("codec.zig");
pub const store = @import("store.zig");
pub const policy = @import("policy.zig");
pub const host = @import("host.zig");

pub const Snapshot = schema.Snapshot;
pub const Content = content.Content;
pub const ContentDocument = content.Document;
pub const Campaign = host.Campaign;
pub const Store = store.Store;
pub const Limits = budget.Limits;
pub const decode = codec.decode;
pub const loadAny = codec.loadAny;
pub const encode = codec.encode;

test {
    std.testing.refAllDecls(@This());
}
