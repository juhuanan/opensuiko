//! Suikoden II Event VM 41-opcode predicate evaluator (`0x8009C9DC..0x8009DB64`).
const std = @import("std");
const packet = @import("packet.zig");
const types = @import("types.zig");
const RoomEvents = packet.RoomEvents;
const PredicateOp = packet.PredicateOp;
const max_actors = packet.max_actors;
const dirToPsx = types.dirToPsx;
const predicateOperandLen = types.predicateOperandLen;

pub fn evalPredicate(self: anytype, room: *const RoomEvents, pred: []const u8, input: anytype, out_talker: *u8) bool {
    out_talker.* = 0xFF;
    const psx_hx: i32 = @divFloor(input.hero_x + room.crop_x, 8);
    const psx_hy: i32 = @divFloor(input.hero_y, 8);
    const psx_dir: u8 = dirToPsx(input.hero_facing);

    var pos: usize = 0;
    while (pos < pred.len) {
        const op = pred[pos];
        if (op == 0xFF) return true;
        if (self.party_args != null) switch (op) {
            // Only the tested coordinate/facing and plain field bits.
            0...4, 6, 7, 9 => {},
            5 => if (input.action) self.expirePartyArgs(),
            else => self.expirePartyArgs(),
        };
        const n_args = predicateOperandLen(op);
        if (pos + 1 + n_args > pred.len) return false;
        const args = pred[pos + 1 .. pos + 1 + n_args];
        pos += 1 + n_args;

        switch (@as(PredicateOp, @fromBackingInt(@intCast(op)))) {
            .always => {},
            .hero_x_between => { // Hero X half-cell in [lo, hi]
                if (psx_hx < args[0] or psx_hx > args[1]) return false;
            },
            .hero_y_between => { // Hero Y half-cell in [lo, hi]
                if (psx_hy < args[0] or psx_hy > args[1]) return false;
            },
            .story_flag_set => { // story[idx] & mask != 0
                if ((self.story[args[0]] & args[1]) == 0) return false;
            },
            .story_flag_clear => { // story[idx] & mask == 0
                if ((self.story[args[0]] & args[1]) != 0) return false;
            },
            .talk_to_actor => { // Hero confirms facing actor slot
                if (!input.action) return false;
                const slot = args[0];
                if (slot >= max_actors) return false;
                const actor = self.actors[slot];
                if (!actor.present or !actor.visible) return false;
                const ax = actor.x - room.crop_x;
                const ay = actor.y;
                const dx: i32 = switch (input.hero_facing) {
                    .left => -16,
                    .right => 16,
                    else => 0,
                };
                const dy: i32 = switch (input.hero_facing) {
                    .up => -16,
                    .down => 16,
                    else => 0,
                };
                if (@abs((input.hero_x + dx) - ax) > 16 or @abs((input.hero_y + dy) - ay) > 16) return false;
                out_talker.* = slot;
            },
            .local_flag_set => { // local_flags & mask != 0
                if ((self.local_flags & args[0]) == 0) return false;
            },
            .local_flag_clear => { // local_flags & mask == 0
                if ((self.local_flags & args[0]) != 0) return false;
            },
            .hero_facing_eq => { // Hero facing direction
                if (psx_dir != args[0]) return false;
            },
            .hero_x_ge => { // Hero X >= val
                if (psx_hx < args[0]) return false;
            },
            .hero_y_ge => { // Hero Y >= val
                if (psx_hy < args[0]) return false;
            },
            .hero_x_le => { // Hero X <= val
                if (psx_hx > args[0]) return false;
            },
            .hero_y_le => { // Hero Y <= val
                if (psx_hy > args[0]) return false;
            },
            .actor_x_between => { // Actor X half-cell in [lo, hi] (`SLUS_009.58 @ 0x8009D268`)
                const slot = args[0];
                if (slot >= max_actors or !self.actors[slot].present) return false;
                const ax_hx = @divTrunc(self.actors[slot].x, 8);
                if (ax_hx < args[1] or ax_hx > args[2]) return false;
            },
            .actor_y_between => { // Actor Y half-cell in [lo, hi] (`SLUS_009.58 @ 0x8009D2B4`)
                const slot = args[0];
                if (slot >= max_actors or !self.actors[slot].present) return false;
                const ay_hy = @divTrunc(self.actors[slot].y, 8);
                if (ay_hy < args[1] or ay_hy > args[2]) return false;
            },
            .party_member_present => { // Active party/guest slot membership (`SLUS_009.58 @ 0x8009D334 -> 0x80072F24`)
                const slots = input.party_slots orelse return false;
                const cid = args[1];
                const in_party = cid != 0 and std.mem.indexOfScalar(u8, &slots, cid) != null;
                if (args[0] == 1) {
                    if (!in_party) return false;
                } else {
                    if (in_party) return false;
                }
            },
            .never => return false, // Always false (`SLUS_009.58 @ 0x8009DB60`)
            .potch_at_least => { // Potch threshold in 100-bit units (`SLUS_009.58 @ 0x8009D36C -> 0x80072E58`)
                const threshold: u32 = @as(u32, args[1]) * 100;
                const enough = input.potch >= threshold;
                if (args[0] == 1) {
                    if (!enough) return false;
                } else {
                    if (enough) return false;
                }
            },
            .aux_flag_set => { // aux_flags & mask != 0
                if ((self.aux_flags & args[0]) == 0) return false;
            },
            .aux_flag_clear => { // aux_flags & mask == 0
                if ((self.aux_flags & args[0]) != 0) return false;
            },
            .hero_facing_ne => { // Hero facing != dir (`SLUS_009.58 @ 0x8009D4F0`)
                if (psx_dir == args[0]) return false;
            },
            .character_status_set, .character_status_clear => {
                const status = self.character_status orelse return false;
                const result = status.query(args[0], args[1], input.party_slots) orelse return false;
                if (result != (op == @backingInt(PredicateOp.character_status_set))) return false;
            },
            .item_count_cmp => { // Item-in-bag / storage count (`SLUS_009.58 @ 0x8009D5B0`: cmp_mode, cat_hi, item_idx, count, skip_storage)
                const cat: u8 = args[1] >> 4;
                const item_idx: u8 = args[2];
                const threshold: u32 = args[3];
                const include_storage = args[4] != 1;
                var total: u32 = 0;
                for (input.bag) |entry| {
                    if (entry.category == cat and entry.index == item_idx) total += entry.qty;
                }
                if (include_storage) {
                    for (input.storage) |entry| {
                        if (entry.category == cat and entry.index == item_idx) total += entry.qty;
                    }
                }
                if (args[0] == 0) {
                    if (total < threshold) return false;
                } else {
                    if (total >= threshold) return false;
                }
            },
            .event_flag_set => { // event_flags[idx] & mask != 0 (`save + 0x9FDF`)
                if ((self.event_flags[args[0]] & args[1]) == 0) return false;
            },
            .event_flag_clear => { // event_flags[idx] & mask == 0
                if ((self.event_flags[args[0]] & args[1]) != 0) return false;
            },
            .temp_flag_set => { // temp_flags[idx] & mask != 0 (`glob + 0x12B0`)
                if ((self.temp_flags[args[0]] & args[1]) == 0) return false;
            },
            .temp_flag_clear => { // temp_flags[idx] & mask == 0
                if ((self.temp_flags[args[0]] & args[1]) != 0) return false;
            },
            .world_x_between => { // World map X base-100 inclusive half-cell bounds
                const min_x = @as(i32, args[0]) * 100 + args[1];
                const max_x = @as(i32, args[2]) * 100 + args[3];
                if (psx_hx < min_x or psx_hx > max_x) return false;
            },
            .world_y_between => { // World map Y base-100 inclusive half-cell bounds
                const min_y = @as(i32, args[0]) * 100 + args[1];
                const max_y = @as(i32, args[2]) * 100 + args[3];
                if (psx_hy < min_y or psx_hy > max_y) return false;
            },
            .castle_level_cmp => { // Castle level (`save + 0x98F8`, `SLUS_009.58 @ 0x8009D7A0`)
                const lvl = self.castle_level;
                switch (args[0]) {
                    0 => if (lvl != args[1]) return false,
                    1 => if (lvl < args[1]) return false,
                    2 => if (lvl > args[1]) return false,
                    else => {},
                }
            },
            .recruit_flag_set => { // recruit_flags[idx] & mask != 0 (`save + 0x98FE`)
                if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) == 0) return false;
            },
            .recruit_flag_clear => { // recruit_flags[idx] & mask == 0
                if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) != 0) return false;
            },
            .actor_facing_cmp => { // Actor facing == / != dir (`SLUS_009.58 @ 0x8009D890`)
                const slot = args[1];
                if (slot >= max_actors or !self.actors[slot].present) return false;
                const actor_dir = dirToPsx(self.actors[slot].facing);
                if (args[0] == 0) {
                    if (actor_dir != args[2]) return false;
                } else {
                    if (actor_dir == args[2]) return false;
                }
            },
            .timer_elapsed => { // Event timer elapsed seconds (`save + 0x9D72`, `SLUS_009.58 @ 0x8009D8F0`)
                const slot = args[1];
                if (slot >= self.timers.len) return false;
                const threshold: u32 = @as(u32, args[2]) * 3600 + @as(u32, args[3]) * 60 + @as(u32, args[4]);
                const elapsed: u32 = self.timers[slot].elapsed_sec;
                if (args[0] == 0) {
                    if (elapsed < threshold) return false;
                } else {
                    if (elapsed > threshold) return false;
                }
            },
            .party_count_cmp => { // Active party member count (`SLUS_009.58 @ 0x8009D994`)
                const slots = input.party_slots orelse return false;
                var count: u8 = 0;
                for (slots[0..6]) |cid| if (cid != 0) {
                    count += 1;
                };
                switch (args[0]) {
                    0 => if (count != args[1]) return false,
                    1 => if (count < args[1]) return false,
                    2 => if (count > args[1]) return false,
                    else => {},
                }
            },
            .weather_cmp => { // Weather / global field byte (`save + 0x94FC`, `SLUS_009.58 @ 0x8009DAF8`)
                if (args[0] == 0) {
                    if (self.weather_state != args[1]) return false;
                } else if (args[0] == 1) {
                    if (self.weather_state == args[1]) return false;
                } else {
                    return false;
                }
            },
            else => return false,
        }
    }
    return true;
}
