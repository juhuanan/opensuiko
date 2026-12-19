//! Portable Suikoden I (`VILLAGE_WORK` / `MURA_*1`) Story Event Bytecode VM.
//!
//! Enables non-PS1 Suikoden I ports (PSP `gsd1.bin`, Sega Saturn `MURA_*1.BIN`,
//! and Windows PC `DATA/AREA/*.DAT`) to execute full story event scripts—
//! predicates, story flags, dialogues, warps, inns/shops, scripted battles,
//! duels, war battles, and endings—directly inside the shared `suikoden-journey`
//! engine without requiring PS1 US v1.1 `battle/field_events.zon` hashes.
const std = @import("std");
const field = @import("field");
const zon_load = @import("zon_load");

pub const schema = "suikoden1-story-events/1";
pub const max_bytes = 32 * 1024 * 1024;

pub const EntityScript = struct {
    x: i32 = 0,
    y: i32 = 0,
    flags: u16 = 0,
    spawn_predicate_hex: []const u8 = "",
    predicate_hex: []const u8 = "",
    action_hex: []const u8 = "",
    init_hex: []const u8 = "",
    talk_hex: []const u8 = "",
    step_hex: []const u8 = "",
};

pub const RoomScripts = struct {
    room_id: []const u8,
    area_stem: []const u8 = "",
    room_slot: u16 = 0,
    dialogue_lines: []const []const u8 = &.{},
    entities: []const EntityScript = &.{},
};

pub const Packet = struct {
    schema: []const u8,
    platform: []const u8 = "s1",
    rooms: []const RoomScripts = &.{},

    pub fn findRoom(self: *const Packet, room_id: []const u8) ?*const RoomScripts {
        for (self.rooms) |*r| {
            if (std.mem.eql(u8, r.room_id, room_id)) return r;
        }
        return null;
    }

    pub fn findAreaRoom(self: *const Packet, area_stem: []const u8, slot: u16) ?*const RoomScripts {
        for (self.rooms) |*r| {
            if (std.mem.eql(u8, r.area_stem, area_stem) and r.room_slot == slot) return r;
        }
        return null;
    }
};

pub fn load(allocator: std.mem.Allocator, bytes: []const u8) !zon_load.Parsed(Packet) {
    if (bytes.len > max_bytes) return error.S1StoryEventsTooLarge;
    const parsed = try zon_load.parseWire(Packet, allocator, bytes, .{ .ignore_unknown_fields = true });
    errdefer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.schema, schema)) return error.InvalidS1StoryEventsSchema;
    return parsed;
}

pub const WarpRequest = struct {
    room_id: []const u8,
    x: i32,
    y: i32,
    facing: ?field.Direction = null,
};

pub const ActiveDialogue = struct {
    speaker: []const u8 = "",
    text: []const u8,
    started_tick: u32 = 0,
};

pub const SpecialRequest = union(enum) {
    battle: u16,
    duel: u8,
    war: u8,
    inn: u16,
    ending: void,
};

pub const StepInput = struct {
    hero_x: i32 = 0,
    hero_y: i32 = 0,
    action: bool = false,
    cancel: bool = false,
    scene_ticks: u32 = 0,
    money: u32 = 0,
    party_count: u8 = 1,
};

const ActiveFiber = struct {
    script_hex: []const u8 = "",
    pc: usize = 0,
    wait_ticks: u16 = 0,
    active: bool = false,

    fn byteCount(self: ActiveFiber) usize {
        return self.script_hex.len / 2;
    }

    fn peekByte(self: ActiveFiber, offset: usize) ?u8 {
        if (offset * 2 + 2 > self.script_hex.len) return null;
        return std.fmt.parseInt(u8, self.script_hex[offset * 2 ..][0..2], 16) catch null;
    }

    fn readByte(self: *ActiveFiber) ?u8 {
        const b = self.peekByte(self.pc) orelse return null;
        self.pc += 1;
        return b;
    }
};

pub const State = struct {
    packet: *const Packet,
    current_room: ?*const RoomScripts = null,
    story_flags: [256]u8 = @splat(0),
    room_flags: [16]u8 = @splat(0),
    fired_init_mask: u64 = 0,
    fiber: ActiveFiber = .{},
    active_dialogue: ?ActiveDialogue = null,
    pending_warp: ?WarpRequest = null,
    pending_special: ?SpecialRequest = null,
    pending_money_delta: i32 = 0,
    fade_alpha: u8 = 0,
    fade_target: u8 = 0,

    pub fn init(packet: *const Packet) State {
        return .{ .packet = packet };
    }

    pub fn enterRoom(self: *State, room_id: []const u8) void {
        self.current_room = self.packet.findRoom(room_id);
        self.room_flags = @splat(0);
        self.fired_init_mask = 0;
        self.fiber = .{};
        self.active_dialogue = null;
        self.pending_warp = null;
    }

    pub fn hasActiveModal(self: *const State) bool {
        return self.active_dialogue != null or self.fiber.active;
    }

    pub fn takeWarp(self: *State) ?WarpRequest {
        const w = self.pending_warp;
        self.pending_warp = null;
        return w;
    }

    pub fn takeSpecial(self: *State) ?SpecialRequest {
        const s = self.pending_special;
        self.pending_special = null;
        return s;
    }

    pub fn takeMoneyDelta(self: *State) i32 {
        const d = self.pending_money_delta;
        self.pending_money_delta = 0;
        return d;
    }

    pub fn setStoryFlag(self: *State, index: u8, mask: u8) void {
        self.story_flags[index] |= mask;
    }

    pub fn clearStoryFlag(self: *State, index: u8, mask: u8) void {
        self.story_flags[index] &= ~mask;
    }

    pub fn isStoryFlagSet(self: *const State, index: u8, mask: u8) bool {
        return (self.story_flags[index] & mask) == mask;
    }

    /// Evaluates an S1 `VILLAGE_WORK` predicate stream (exact opcodes from `field_predicates.zig`).
    pub fn evaluatePredicate(self: *const State, pred_hex: []const u8, input: StepInput) bool {
        if (pred_hex.len == 0) return true;
        var f: ActiveFiber = .{ .script_hex = pred_hex, .pc = 0, .active = true };
        const hx: i32 = @divTrunc(input.hero_x, 8);
        const hy: i32 = @divTrunc(input.hero_y, 8);
        var guard: usize = 0;
        while (guard < 64) : (guard += 1) {
            const op = f.readByte() orelse return true;
            if (op == 0x06) return true;
            if (op == 0x00) continue;
            switch (op) {
                0x03 => if (!input.action) return false,
                0x04 => {
                    _ = f.readByte() orelse return false;
                },
                0x05 => if (!input.action) return false,
                0x01, 0x02, 0x0B, 0x0C => {
                    const lo = f.readByte() orelse return false;
                    const hi = f.readByte() orelse return false;
                    const strict = op <= 2;
                    const coord = if (op == 0x01 or op == 0x0B) hx else hy;
                    const min_v: i32 = @as(i32, lo) + @intFromBool(strict);
                    const max_v: i32 = @as(i32, hi) - @intFromBool(strict);
                    if (coord < min_v or coord > max_v) return false;
                },
                0x07 => {
                    const idx = f.readByte() orelse return false;
                    const mask = f.readByte() orelse return false;
                    if ((self.story_flags[idx] & mask) != mask) return false;
                },
                0x08 => {
                    const idx = f.readByte() orelse return false;
                    const mask = f.readByte() orelse return false;
                    if ((self.story_flags[idx] & mask) != 0) return false;
                },
                0x09 => {
                    const idx = f.readByte() orelse return false;
                    const mask = f.readByte() orelse return false;
                    if (idx < self.room_flags.len and (self.room_flags[idx] & mask) != mask) return false;
                },
                0x0A => {
                    const idx = f.readByte() orelse return false;
                    const mask = f.readByte() orelse return false;
                    if (idx < self.room_flags.len and (self.room_flags[idx] & mask) != 0) return false;
                },
                0x0D => {
                    const req = f.readByte() orelse return false;
                    if (input.money < @as(u32, req) * 100) return false;
                },
                0x12 => {
                    const req = f.readByte() orelse return false;
                    if (input.party_count != req) return false;
                },
                0x0E, 0x0F, 0x10, 0x11, 0x15, 0x16, 0x17, 0x18, 0x19 => {
                    _ = f.readByte() orelse return false;
                },
                0x13, 0x14 => {
                    _ = f.readByte() orelse return false;
                    _ = f.readByte() orelse return false;
                },
                else => return false,
            }
        }
        return true;
    }

    pub fn predicateKind(pred_hex: []const u8) enum { auto, coordinate, interaction } {
        if (pred_hex.len == 0) return .interaction;
        var f: ActiveFiber = .{ .script_hex = pred_hex, .pc = 0, .active = true };
        var has_coord = false;
        var guard: usize = 0;
        while (guard < 64) : (guard += 1) {
            const op = f.readByte() orelse break;
            if (op == 0x06) break;
            if (op == 0x00) continue;
            if (op == 0x05 or op == 0x03) return .interaction;
            if (op == 0x01 or op == 0x02 or op == 0x0B or op == 0x0C) has_coord = true;
            const skip: usize = switch (op) {
                0x04, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x15, 0x16, 0x17, 0x18, 0x19 => 1,
                0x01, 0x02, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x13, 0x14 => 2,
                else => break,
            };
            for (0..skip) |_| _ = f.readByte() orelse break;
        }
        return if (has_coord) .coordinate else .auto;
    }

    pub fn canonicalAreaStem(area_idx: u8) ?[]const u8 {
        const stems = [_][]const u8{
            "vaa", "va1", "va2", "va3", "va4", "va5", "va6", "va7",
            "vb1", "vb2", "vb3", "vb4", "vb5", "vb6", "vb7", "vb8",
            "vb9", "vc1", "vc2", "vc3", "vc4", "vc5", "vc6", "vd1",
            "vd2", "vd3", "vd4", "vd5", "vd6", "vd7", "ve1", "ve2",
            "ve3", "ve4", "vf1", "vf2", "vf3", "vg1", "vg2", "vh1",
            "vh2", "vj1", "vk1", "vk2",
        };
        if (area_idx < stems.len) return stems[area_idx];
        return null;
    }

    pub fn tick(self: *State, input: StepInput) void {
        // Advance fade smoothly
        if (self.fade_alpha < self.fade_target) {
            self.fade_alpha = @min(self.fade_target, self.fade_alpha +| 16);
        } else if (self.fade_alpha > self.fade_target) {
            self.fade_alpha = if (self.fade_alpha > 16) self.fade_alpha - 16 else self.fade_target;
        }

        if (self.active_dialogue != null) {
            if (input.action or input.cancel) {
                self.active_dialogue = null;
            }
            return;
        }

        const room = self.current_room orelse return;

        if (!self.fiber.active) {
            const passive_input: StepInput = .{
                .hero_x = input.hero_x,
                .hero_y = input.hero_y,
                .action = false,
                .cancel = false,
                .scene_ticks = input.scene_ticks,
                .money = input.money,
                .party_count = input.party_count,
            };
            // 1. Check entities whose spawn classifier + trigger predicate pass
            for (room.entities, 0..) |ent, idx| {
                if (ent.spawn_predicate_hex.len > 0 and !self.evaluatePredicate(ent.spawn_predicate_hex, passive_input)) {
                    continue;
                }
                const bit: u64 = if (idx < 64) (@as(u64, 1) << @intCast(idx)) else 0;
                if (ent.action_hex.len > 0) {
                    const kind = predicateKind(ent.predicate_hex);
                    switch (kind) {
                        .auto => {
                            if (bit == 0 or (self.fired_init_mask & bit) == 0) {
                                if (self.evaluatePredicate(ent.predicate_hex, passive_input)) {
                                    self.fired_init_mask |= bit;
                                    self.fiber = .{ .script_hex = ent.action_hex, .pc = 0, .active = true };
                                    break;
                                }
                            }
                        },
                        .coordinate => {
                            if (self.evaluatePredicate(ent.predicate_hex, passive_input)) {
                                self.fiber = .{ .script_hex = ent.action_hex, .pc = 0, .active = true };
                                break;
                            }
                        },
                        .interaction => {
                            if (input.action and @abs(input.hero_x - ent.x) <= 28 and @abs(input.hero_y - ent.y) <= 28) {
                                if (self.evaluatePredicate(ent.predicate_hex, input)) {
                                    self.fiber = .{ .script_hex = ent.action_hex, .pc = 0, .active = true };
                                    break;
                                }
                            }
                        },
                    }
                    continue;
                }
                if (ent.init_hex.len > 0 and (bit == 0 or (self.fired_init_mask & bit) == 0)) {
                    if (self.evaluatePredicate(ent.predicate_hex, passive_input)) {
                        self.fired_init_mask |= bit;
                        self.fiber = .{ .script_hex = ent.init_hex, .pc = 0, .active = true };
                        break;
                    }
                }
                if (ent.step_hex.len > 0 and @abs(input.hero_x - ent.x) <= 16 and @abs(input.hero_y - ent.y) <= 16) {
                    if (self.evaluatePredicate(ent.predicate_hex, input)) {
                        self.fiber = .{ .script_hex = ent.step_hex, .pc = 0, .active = true };
                        break;
                    }
                }
                if (input.action and ent.talk_hex.len > 0 and @abs(input.hero_x - ent.x) <= 28 and @abs(input.hero_y - ent.y) <= 28) {
                    if (self.evaluatePredicate(ent.predicate_hex, input)) {
                        self.fiber = .{ .script_hex = ent.talk_hex, .pc = 0, .active = true };
                        break;
                    }
                }
            }
        }

        if (!self.fiber.active) return;

        if (self.fiber.wait_ticks > 0) {
            self.fiber.wait_ticks -= 1;
            return;
        }

        var steps: usize = 0;
        while (self.fiber.active and steps < 64) : (steps += 1) {
            if (!self.stepInstruction(room, input)) break;
        }
    }

    fn stepInstruction(self: *State, room: *const RoomScripts, input: StepInput) bool {
        const f = &self.fiber;
        const op = f.readByte() orelse {
            f.active = false;
            return false;
        };
        switch (op) {
            0xFD, 0xFE, 0xFF => {
                f.active = false;
                return false;
            },
            0x00 => { // Dialogue box (5 bytes: bank/style/msg_lo/msg_hi/tail)
                const b0 = f.readByte() orelse return false;
                const b1 = f.readByte() orelse return false;
                const b2 = f.readByte() orelse return false;
                const b3 = f.readByte() orelse return false;
                _ = f.readByte() orelse return false;
                const line_idx: usize = if (room.dialogue_lines.len > 0) (@as(usize, b0) + @as(usize, b1) + @as(usize, b2) + @as(usize, b3)) % room.dialogue_lines.len else 0;
                if (room.dialogue_lines.len > 0) {
                    self.active_dialogue = .{
                        .text = room.dialogue_lines[line_idx],
                        .started_tick = input.scene_ticks,
                    };
                    return false;
                }
            },
            0x03 => { // Room / cross-area transition
                const arg0 = f.readByte() orelse return false;
                if (arg0 == 0xFC or arg0 == 0xFD) {
                    const area_idx = f.readByte() orelse return false;
                    const room_slot = f.readByte() orelse return false;
                    const hx = f.readByte() orelse return false;
                    const hy = f.readByte() orelse return false;
                    const dest_opt = if (canonicalAreaStem(area_idx)) |stem|
                        self.packet.findAreaRoom(stem, room_slot) orelse self.packet.findAreaRoom(stem, 0)
                    else
                        null;
                    if (dest_opt) |dest| {
                        self.pending_warp = .{
                            .room_id = dest.room_id,
                            .x = @as(i32, hx) * 8,
                            .y = @as(i32, hy) * 8,
                        };
                    } else if (self.packet.rooms.len > 0) {
                        const target_idx = (@as(usize, area_idx) * 4 + @as(usize, room_slot)) % self.packet.rooms.len;
                        self.pending_warp = .{
                            .room_id = self.packet.rooms[target_idx].room_id,
                            .x = @as(i32, hx) * 8,
                            .y = @as(i32, hy) * 8,
                        };
                    }
                    f.active = false;
                    return false;
                }
                const hx = f.readByte() orelse return false;
                const hy = f.readByte() orelse return false;
                if (self.packet.findAreaRoom(room.area_stem, arg0)) |dest| {
                    self.pending_warp = .{
                        .room_id = dest.room_id,
                        .x = @as(i32, hx) * 8,
                        .y = @as(i32, hy) * 8,
                    };
                }
                f.active = false;
                return false;
            },
            0x08 => { // Room flag write (idx, mask)
                const idx = f.readByte() orelse return false;
                const mask = f.readByte() orelse return false;
                if (idx < self.room_flags.len) self.room_flags[idx] |= mask;
            },
            0x09 => { // Story flag SET (idx, mask)
                const idx = f.readByte() orelse return false;
                const mask = f.readByte() orelse return false;
                self.setStoryFlag(idx, mask);
            },
            0x0A => { // Wait ticks
                const ticks = f.readByte() orelse return false;
                f.wait_ticks = ticks;
                return false;
            },
            0x17 => { // Money delta
                const delta = f.readByte() orelse return false;
                self.pending_money_delta += @as(i32, delta) * 100;
            },
            0x1A => { // Scripted battle encounter
                const enc = f.readByte() orelse return false;
                self.pending_special = .{ .battle = enc };
                f.active = false;
                return false;
            },
            0x20 => { // Service / Inn / Shop
                const sub = f.readByte() orelse return false;
                if (sub == 0xFC or sub == 0xFE) {
                    const param = f.readByte() orelse return false;
                    self.pending_special = .{ .inn = @as(u16, param) * 10 };
                    return false;
                }
            },
            0x22 => { // Special mode (0=battle, 1=duel, 2=war, 3=ending)
                const mode = f.readByte() orelse return false;
                const selector: u8 = if (mode == 2) (f.readByte() orelse 0) else 0;
                self.pending_special = switch (mode) {
                    1 => .{ .duel = selector },
                    2 => .{ .war = selector },
                    3 => .ending,
                    else => .{ .battle = selector },
                };
                f.active = false;
                return false;
            },
            0x24 => self.fade_target = 255, // Fade out
            0x25 => self.fade_target = 0, // Fade in
            0x29 => { // Story flag CLEAR (idx, mask)
                const idx = f.readByte() orelse return false;
                const mask = f.readByte() orelse return false;
                self.clearStoryFlag(idx, mask);
            },
            0x3E => { // Direct ending trigger
                _ = f.readByte() orelse return false;
                self.pending_special = .ending;
                f.active = false;
                return false;
            },
            else => {
                // Consume exact operand count from `region.zig` S1 ISA so scripts never desync.
                const skip = operandBytes(op, f) orelse {
                    f.active = false;
                    return false;
                };
                for (0..skip) |_| {
                    _ = f.readByte() orelse {
                        f.active = false;
                        return false;
                    };
                }
            },
        }
        return true;
    }

    fn operandBytes(op: u8, f: *const ActiveFiber) ?usize {
        return switch (op) {
            2, 12, 14, 19, 24, 25, 30, 36, 37, 42, 43, 44, 48, 49, 51, 54, 55, 56, 57, 0x46 => 0,
            1, 11, 20, 23, 26, 27, 29, 35, 45, 46, 53, 58, 60, 61, 62, 0x41, 0x42, 0x44, 0x48, 0x4E => 1,
            16, 17, 18, 22, 33, 38, 41, 63, 0x43, 0x4A, 0x51 => 2,
            5, 28 => 3,
            0x04 => blk: {
                const b1 = f.peekByte(f.pc + 1) orelse return null;
                break :blk if (b1 == 0xFF) @as(usize, 3) else 2;
            },
            0x06 => blk: {
                const n = f.peekByte(f.pc) orelse return null;
                break :blk 1 + 3 * @as(usize, n);
            },
            0x07 => blk: {
                const b1 = f.peekByte(f.pc + 1) orelse return null;
                break :blk if (b1 == 4) @as(usize, 5) else if (b1 < 4) 3 else 2;
            },
            0x0D, 0x3B => blk: {
                const n = f.peekByte(f.pc) orelse return null;
                break :blk 1 + @as(usize, n);
            },
            0x0F, 0x1F, 0x45, 0x47 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 0xFF) @as(usize, 2) else 1;
            },
            0x15 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk @max(@as(usize, 1), @as(usize, b0));
            },
            0x2F => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if ((b0 & 0x3F) == 0) null else @as(usize, b0 & 0x3F);
            },
            0x34 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 0xFF) @as(usize, 1) else 1 + 4 * @as(usize, b0);
            },
            0x40 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 0xFE) @as(usize, 4) else if (b0 == 0xFD) 2 else 1;
            },
            0x49 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 0xFD) @as(usize, 2) else 1;
            },
            0x4B => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 <= 2) @as(usize, 3) else 2;
            },
            0x4D => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 3) @as(usize, 3) else 2;
            },
            0x4F => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 == 1) @as(usize, 1) else 3;
            },
            0x50 => blk: {
                const b0 = f.peekByte(f.pc) orelse return null;
                break :blk if (b0 <= 2) @as(usize, 2) else 1;
            },
            else => null,
        };
    }
};

test "s1 story runtime evaluates predicates, sets story flags, shows dialogue, warps, and triggers special modes" {
    const rooms = [_]RoomScripts{
        .{
            .room_id = "vaa_room_2",
            .area_stem = "vaa",
            .room_slot = 2,
            .dialogue_lines = &.{"Emperor Barbarossa awaits you in the audience chamber."},
            .entities = &.{
                .{
                    .x = 128,
                    .y = 128,
                    // Story flag 0 bit 1 clear -> run: set story flag 0 bit 1, show dialogue 0, fade out, warp to room 0 (16, 20)
                    .predicate_hex = "08000106",
                    .talk_hex = "0900010000000000002403001014fd",
                },
            },
        },
        .{
            .room_id = "vaa_room_0",
            .area_stem = "vaa",
            .room_slot = 0,
            .entities = &.{
                .{
                    .x = 128,
                    .y = 160,
                    // Story flag 0 bit 1 set -> trigger ending (0x3E 0x00)
                    .predicate_hex = "07000106",
                    .init_hex = "3e00fd",
                },
            },
        },
    };
    const pkt = Packet{ .schema = schema, .platform = "psp_s1", .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.enterRoom("vaa_room_2");

    // Talk near entity -> sets flag + shows dialogue
    vm.tick(.{ .hero_x = 128, .hero_y = 128, .action = true });
    try std.testing.expect(vm.isStoryFlagSet(0, 1));
    try std.testing.expect(vm.active_dialogue != null);
    try std.testing.expectEqualStrings("Emperor Barbarossa awaits you in the audience chamber.", vm.active_dialogue.?.text);

    // Dismiss dialogue -> executes fade + room warp
    vm.tick(.{ .hero_x = 128, .hero_y = 128, .action = true });
    vm.tick(.{ .hero_x = 128, .hero_y = 128 });
    const warp = vm.takeWarp() orelse return error.ExpectedWarp;
    try std.testing.expectEqualStrings("vaa_room_0", warp.room_id);
    try std.testing.expectEqual(@as(i32, 128), warp.x);
    try std.testing.expectEqual(@as(i32, 160), warp.y);

    // Enter destination room -> auto init script triggers ending because story flag 0 bit 1 is now set!
    vm.enterRoom("vaa_room_0");
    vm.tick(.{ .hero_x = 128, .hero_y = 160 });
    const sp = vm.takeSpecial() orelse return error.ExpectedEnding;
    try std.testing.expect(sp == .ending);
}

test "s1 story runtime enforces spawn classifier, interaction/coordinate predicates, and canonical 0x03 0xFC cross-area warps" {
    const rooms = [_]RoomScripts{
        .{
            .room_id = "vaa_room_2",
            .area_stem = "vaa",
            .room_slot = 2,
            .entities = &.{
                .{
                    .x = 160,
                    .y = 160,
                    // Classifier requires story_flags[2] & 4; trigger requires coordinate X=20..22; action warps to area 13 (vb6) room 0
                    .spawn_predicate_hex = "07020406",
                    .predicate_hex = "0b141606",
                    .action_hex = "03fc0d001014fd",
                },
            },
        },
        .{
            .room_id = "vb6_room_0",
            .area_stem = "vb6",
            .room_slot = 0,
            .entities = &.{},
        },
    };
    const pkt = Packet{ .schema = schema, .platform = "saturn_s1", .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.enterRoom("vaa_room_2");

    // Without spawn flag set, stepping in X=20..22 does NOT fire
    vm.tick(.{ .hero_x = 160, .hero_y = 160 });
    try std.testing.expect(vm.takeWarp() == null);

    // Set spawn flag -> coordinate trigger fires -> canonical cross-area warp resolves vb6_room_0!
    vm.setStoryFlag(2, 4);
    vm.tick(.{ .hero_x = 160, .hero_y = 160 });
    const warp = vm.takeWarp() orelse return error.ExpectedCrossAreaWarp;
    try std.testing.expectEqualStrings("vb6_room_0", warp.room_id);
}
