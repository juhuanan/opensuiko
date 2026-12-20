//! Adapter from the caller host to the current transaction engines.
//!
//! The host is deliberately engine-agnostic.  This adapter is the only file in
//! the pack that imports `field`; it maps the packet's native item ids to the
//! current `items.Id` enum and delegates to `game_state.Progress` and
//! `storage.Storage`.  An identity the current enum does not carry is refused
//! as `UnsupportedItem` rather than substituted.
const field = @import("field");

pub const Adapter = struct {
    state: *field.State,

    pub fn engine(self: *Adapter) *Adapter {
        return self;
    }

    fn rules(self: *Adapter) !field.items.Rules {
        return self.state.item_rules orelse error.EngineUnavailable;
    }

    fn item(native_id: u16) ?field.items.Id {
        return switch (native_id) {
            25 => .medicine,
            26 => .antitoxin,
            71 => .needle,
            72 => .mega_medicine,
            else => null,
        };
    }

    pub fn buy(self: *Adapter, member: usize, native_id: u16) anyerror!void {
        const id = item(native_id) orelse return error.UnsupportedItem;
        try self.state.progress.buyItem(try self.rules(), id, member);
    }

    pub fn sell(self: *Adapter, member: usize, slot: usize) anyerror!void {
        try self.state.progress.sellItem(try self.rules(), member, slot);
    }

    pub fn deposit(self: *Adapter, member: usize, slot: usize) anyerror!void {
        if (member >= self.state.progress.party.len) return error.InvalidMember;
        try self.state.progress.storage.deposit(&self.state.progress.party.at(member).inventory, slot);
    }

    pub fn withdraw(self: *Adapter, member: usize, native_id: u16) anyerror!void {
        if (member >= self.state.progress.party.len) return error.InvalidMember;
        const id = item(native_id) orelse return error.UnsupportedItem;
        try self.state.progress.storage.withdraw(&self.state.progress.party.at(member).inventory, id);
    }

    pub fn appraise(self: *Adapter, member: usize, slot: usize) anyerror!void {
        try self.state.progress.appraise(try self.rules(), member, slot);
    }

    pub fn sharpen(_: *Adapter, _: usize, _: u8) anyerror!void {
        return error.EngineUnavailable;
    }

    pub fn attach(_: *Adapter, _: usize, _: u8, _: usize) anyerror!void {
        return error.EngineUnavailable;
    }

    pub fn detach(_: *Adapter, _: usize) anyerror!void {
        return error.EngineUnavailable;
    }
};
