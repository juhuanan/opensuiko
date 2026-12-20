//! Suikoden II Event VM 135-slot opcode executor (`0x800ECBB0`, `0x00..0x86`).
const std = @import("std");
const field = @import("field");
const packet = @import("packet.zig");
const types = @import("types.zig");
const program = packet.program;
const RoomEvents = packet.RoomEvents;
const EventOp = packet.EventOp;
const max_actors = packet.max_actors;
const LiveChoice = types.LiveChoice;
const StageStep = types.StageStep;
const WarpRequest = types.WarpRequest;
const psxToDir = types.psxToDir;
const region13ServiceKind = types.region13ServiceKind;

pub fn readByte(f: anytype) ?u8 {
    const b = f.peekByte(f.pc) orelse {
        f.active = false;
        return null;
    };
    f.pc += 1;
    return b;
}

pub fn jumpToLabel(f: anytype, target_label: u8) void {
    const total = f.byteLen();
    var scan: usize = 0;
    while (scan + 1 < total) {
        if (f.peekByte(scan) == 0xFF) {
            if (f.peekByte(scan + 1) == target_label) {
                f.pc = scan + 2;
                return;
            }
            scan += 2;
        } else {
            scan += 1;
        }
    }
}

pub fn execOpcode(self: anytype, room: *const RoomEvents, fiber_idx: u8, input: anytype) bool {
    var f = &self.fibers[fiber_idx];
    const opcode_pc = f.pc;
    const op = readByte(f) orelse return false;
    if (op == 0x73) if (self.packet.level_floors) |rows| {
        f.pc = opcode_pc;
        self.applyLevel(room, fiber_idx, rows, input.levels) catch |err| {
            self.level_hold = err;
            self.level_wait = .{ .visit = self.room_visit, .fiber = fiber_idx, .event = f.event_index, .pc = opcode_pc };
            return false;
        };
        return true;
    };
    if (self.cold_unformed_varia and !self.quietUnformedVaria(f, op, opcode_pc))
        self.cold_unformed_varia = false;
    switch (op) {
        // These are physical-roster writers or leave the admitted
        // ordinary field owner. A73 is different: VARIA stats only.
        0x0d, 0x20, 0x23, 0x2a, 0x3e, 0x53, 0x69, 0x71 => self.invalidatePartyOrigin(),
        // 800A262C writes the *field VM* override. Its later indexed
        // portrait branch isn't admitted; never borrow the old FF.
        0x4e => self.face_override = null,
        else => {},
    }
    // These resident operations only touch field flags/fast mode/input
    // lock/wait. Other implemented or unknown paths may share scratch.
    const quiet_path = op == 5 and self.quietPartyPath(room, fiber_idx, opcode_pc, input);
    if (self.party_args) |s| {
        const consumer = op == 0x46 and s.fiber == fiber_idx and s.call.event == f.event_index and s.call.pc == opcode_pc;
        if (!consumer and !quiet_path) self.expirePartyArgs();
    }
    switch (op) {
        5 => if (!quiet_path) {
            self.program_args = program.unknown;
        },
        0x09, 0x0a, 0x24, 0x25, 0x2e, 0x2f, 0x35, 0x36, 0x39, 0x3a, 0x46, 0x49, 0x70, 0x86 => {},
        else => self.program_args = program.unknown,
    }
    if (op == 0x48 and self.packet.actor_effects != null) {
        f.pc = opcode_pc;
        return self.stepActorEffect(room, fiber_idx, input) catch |e| {
            f.actor_hold = e;
            self.actor_hold = e;
            return false;
        };
    }
    if (self.packet.actor_paths != null) {
        switch (op) {
            2, 3, 4, 5, 0x2b, 0x30, 0x31 => |actor_op| actor: {
                if ((actor_op == 4 or actor_op == 0x2b or actor_op == 0x30) and self.packet.actor_motion == null) {
                    // Preserve the old unsupported dispatch; it could not
                    // certify a speed after encountering the real writer.
                    if (actor_op == 0x2b) if (f.peekByte(f.pc)) |slot| {
                        if (slot == 0) self.hero_speed = null else if (slot < max_actors) self.actors[slot].script_speed = null;
                    };
                    break :actor;
                }
                f.pc = opcode_pc;
                if (f.actor_hold != null) return false;
                return self.scriptedActor(room, fiber_idx, input) catch |err| {
                    self.expirePartyArgs();
                    f.actor_hold = err;
                    self.actor_hold = err; // diagnostic only; never a grant to another fiber
                    return false;
                };
            },
            0x32 => {
                f.pc = opcode_pc; // only the qualified issuing fork may jump beyond its own join
                f.actor_hold = error.UnboundS2ActorJoin;
                self.actor_hold = f.actor_hold;
                return false;
            },
            0x21, 0x22, 0x40, 0x41, 0x4b => self.reserved_single = false,
            else => {},
        }
    }
    switch (op) {
        0x00 => { // Show actor
            const slot = readByte(f) orelse return false;
            if (slot == 0 and self.effect_hero_visible != null) self.effect_hero_visible = true;
            if (slot < max_actors and self.actors[slot].present) self.actors[slot].visible = true;
        },
        0x01 => { // Hide actor
            const slot = readByte(f) orelse return false;
            if (slot == 0 and self.effect_hero_visible != null) self.effect_hero_visible = false;
            if (slot < max_actors) self.actors[slot].visible = false;
        },
        0x02 => { // Place actor (slot, hx, hy)
            const slot = readByte(f) orelse return false;
            const hx = readByte(f) orelse return false;
            const hy = readByte(f) orelse return false;
            if (slot < max_actors and self.actors[slot].present) {
                self.actors[slot].x = @as(i32, hx) * 8;
                self.actors[slot].y = @as(i32, hy) * 8;
            }
        },
        0x03 => { // Set actor facing (slot, dir)
            const slot = readByte(f) orelse return false;
            const dir = readByte(f) orelse return false;
            if (slot < max_actors and self.actors[slot].present) {
                self.actors[slot].facing = psxToDir(dir);
            }
        },
        0x04 => { // Direct actor move fallback when actor_motion is unbound (slot, hx, hy, axis)
            const slot = readByte(f) orelse return false;
            const hx = readByte(f) orelse return false;
            const hy = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            if (slot < max_actors and self.actors[slot].present) {
                self.actors[slot].x = @as(i32, hx) * 8;
                self.actors[slot].y = @as(i32, hy) * 8;
            }
        },
        0x05 => { // Actor movement path (`slot`, step pairs until `0x1E` terminator)
            const slot = readByte(f) orelse return false;
            var steps: usize = 0;
            while (steps < 64) : (steps += 1) {
                const b = readByte(f) orelse return false;
                if (b == 0x1E) break;
                const amt = readByte(f) orelse return false;
                if (slot < max_actors and self.actors[slot].present) {
                    const dist: i32 = @as(i32, amt) * 8;
                    switch (b) {
                        0x00 => {
                            self.actors[slot].y += dist;
                            self.actors[slot].facing = .down;
                        },
                        0x01 => {
                            self.actors[slot].y -= dist;
                            self.actors[slot].facing = .up;
                        },
                        0x02 => {
                            self.actors[slot].x -= dist;
                            self.actors[slot].facing = .left;
                        },
                        0x03 => {
                            self.actors[slot].x += dist;
                            self.actors[slot].facing = .right;
                        },
                        else => {},
                    }
                }
            }
        },
        0x07 => { // Set transition param
            _ = readByte(f) orelse return false;
        },
        0x08 => {}, // NOP
        0x09 => { // Story flag OR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.story[idx] |= mask;
        },
        0x0A => { // Story flag CLEAR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            if (mask == 0xFE) self.story[idx] = 0 else self.story[idx] &= ~mask;
        },
        0x0B => { // Screen fade (mode, p1, p2) (`SLUS_009.58 @ 0x8009E724`)
            self.fade_mode = readByte(f) orelse return false;
            self.fade_speed = readByte(f) orelse return false;
            self.fade_target = readByte(f) orelse return false;
            if (self.fade_mode == 1 or self.fade_mode == 3) {
                if (self.fade_alpha == 0) self.fade_alpha = 255;
            }
        },
        0x0C => { // Same-area Room Warp (scene_idx, hx, hy)
            const target_scene = readByte(f) orelse return false;
            const hx = readByte(f) orelse return false;
            const hy = readByte(f) orelse return false;
            const px: i32 = @as(i32, hx) * 8;
            const py: i32 = @as(i32, hy) * 8;
            if (self.packet.findSceneTarget(room.region, room.area, target_scene, px)) |dest| {
                self.pending_warp = .{
                    .room_id = dest.room_id,
                    .x = px - dest.crop_x,
                    .y = py,
                    .same_overlay = true,
                };
                f.active = false;
                return false;
            }
        },
        0x0D, 0x23 => { // Cross-area Warp (mode, region, area, room, hx, hy)
            const mode = readByte(f) orelse return false;
            if (mode == 5 or mode == 7 or mode == 8) {
                const region = readByte(f) orelse return false;
                const area = readByte(f) orelse return false;
                const scene = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                if (self.resolveAreaWarp(region, area, scene, hx, hy)) |warp| {
                    self.pending_warp = warp;
                    f.active = false;
                    return false;
                }
            }
        },
        0x12 => { // Wait for button confirm
            if (!input.action) {
                f.pc -= 1;
                return false;
            }
        },
        0x14 => { // Open dialogue box (mode, x, y)
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
        },
        0x15 => {}, // Close dialogue box
        0x16 => { // Set dialogue param
            _ = readByte(f) orelse return false;
        },
        0x17 => { // Talker speaks dialogue (bank, idx)
            const bank = readByte(f) orelse return false;
            const idx = readByte(f) orelse return false;
            self.openDialogue(room, fiber_idx, f.talking_actor, bank, idx, input.scene_ticks);
            return false;
        },
        0x18 => { // Actor speaks dialogue (slot, bank, idx)
            const slot = readByte(f) orelse return false;
            const bank = readByte(f) orelse return false;
            const idx = readByte(f) orelse return false;
            self.openDialogue(room, fiber_idx, slot, bank, idx, input.scene_ticks);
            return false;
        },
        0x19 => { // Actor speaks dialogue with explicit char_id (slot, cid, bank, idx)
            const slot = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            const bank = readByte(f) orelse return false;
            const idx = readByte(f) orelse return false;
            self.openDialogue(room, fiber_idx, slot, bank, idx, input.scene_ticks);
            return false;
        },
        0x1A => { // Narration dialogue (bank, idx)
            const bank = readByte(f) orelse return false;
            const idx = readByte(f) orelse return false;
            self.openDialogue(room, fiber_idx, 0xFF, bank, idx, input.scene_ticks);
            return false;
        },
        0x1B => { // 6-byte camera/screen control
            for (0..6) |_| _ = readByte(f) orelse return false;
        },
        0x1C => {
            // Older packets predate qualified pan sites and keep the
            // original port's unsupported stop, not an invented pan.
            const rows = self.packet.camera_pans orelse {
                f.active = false;
                return false;
            };
            f.pc = opcode_pc;
            if (f.camera_block != null) return false;
            const site = (if (f.camera_pan) |p| (if (p.visit == self.room_visit) p.site else null) else program.pan.lookup(rows, room.room_id, f.event_index, opcode_pc)) orelse {
                f.camera_block = .source;
                return false;
            };
            if (f.event_index >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex) or
                !site.matches(f.script_hex, room.room_id, f.event_index, opcode_pc))
            {
                f.camera_block = .source;
                return false;
            }
            if (f.camera_pan) |*pan| {
                pan.x +%= site.dx_q16;
                pan.y +%= site.dy_q16;
                self.camera.position = .{ .x = @intCast(pan.x >> 16), .y = @intCast(pan.y >> 16) };
                self.camera.override = true;
                pan.remaining -= 1;
                if (pan.remaining != 0) return false;
                f.camera_pan = null;
                f.pc = site.after();
            } else {
                const origin = self.camera.position orelse {
                    // A future, different hero position cannot retroactively
                    // satisfy this issue. In particular don't assume (0,0).
                    f.camera_block = .origin;
                    return false;
                };
                self.camera.mode = .manual;
                f.camera_pan = .{ .site = site, .visit = self.room_visit, .x = @as(i32, origin.x) << 16, .y = @as(i32, origin.y) << 16, .remaining = site.updates };
                return false; // phase 0 only; even fast mode must yield
            }
        },
        0x1D, 0x4C => {
            // Other original camera writers (8009FB18, 8009FE00) have
            // unbound multiframe state. Preserve the existing unsupported
            // stop and never give their unknown output to a later A1C.
            if (self.packet.camera_pans != null) {
                self.camera = .{ .unbound_writer = true };
                for (&self.fibers) |*other| if (other.camera_pan != null) {
                    other.camera_block = .origin;
                };
            }
            f.active = false;
            return false;
        },
        0x24 => { // Local room flag OR
            const mask = readByte(f) orelse return false;
            self.local_flags |= mask;
        },
        0x25 => { // Local room flag CLEAR
            const mask = readByte(f) orelse return false;
            if (mask == 0xFE) self.local_flags = 0 else self.local_flags &= ~mask;
        },
        0x28 => { // Interactive choice menu (`slot`, `hdr`, `count`, `count` pairs of `(bank, idx)`)
            const slot = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            const count = readByte(f) orelse return false;
            var choice = LiveChoice{
                .count = @min(count, 4),
                .owner_fiber = fiber_idx,
            };
            if (slot < max_actors and self.actors[slot].present) {
                choice.speaker = self.actors[slot].name;
                choice.portrait = self.actors[slot].portrait;
            }
            for (0..count) |ci| {
                const bank = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                if (ci < 4) {
                    if (bank < room.dialogue_banks.len and idx < room.dialogue_banks[bank].len) {
                        choice.options[ci] = self.expandTokensInto(room.dialogue_banks[bank][idx], &self.choice_bufs[ci]);
                    } else if (idx < room.dialogues.len) {
                        choice.options[ci] = self.expandTokensInto(room.dialogues[idx], &self.choice_bufs[ci]);
                    }
                }
            }
            if (choice.count > 0) {
                self.active_choice = choice;
                return false;
            }
        },
        0x29 => { // Branch jump table (`SLUS_009.58 @ 0x800A19D8`: `count`, `count` label IDs)
            const n = readByte(f) orelse return false;
            var target_label: u8 = 0;
            const chosen = if (n > 0 and self.last_choice < n) self.last_choice else 0;
            for (0..n) |bi| {
                const lbl = readByte(f) orelse return false;
                if (bi == chosen) target_label = lbl;
            }
            jumpToLabel(f, target_label);
        },
        0x2A => { // 8009F614..F72C: six operands including return half-cell coordinates
            const selector = readByte(f) orelse return false;
            const region = readByte(f) orelse return false;
            const area = readByte(f) orelse return false;
            const scene = readByte(f) orelse return false;
            const hx = readByte(f) orelse return false;
            const hy = readByte(f) orelse return false;
            self.pendBattle(room, f, opcode_pc, null, selector);
            self.pending_battle.?.site.war_return = .{ .region = region, .area = area, .scene = scene, .hx = hx, .hy = hy };
            return false;
        },
        0x2B => { // Actor speed fallback (`slot`, `speed`)
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
        },
        0x2C => if (self.packet.camera_pans != null) {
            self.camera.mode = .manual; // 8009DEAC sets 0x2000; no coordinate write
        },
        0x2D => if (self.packet.camera_pans != null) {
            self.camera.mode = .follow; // 8009DEC0 clears only that bit, not fiber work
        },
        0x2E => f.fast_mode = true,
        0x2F => f.fast_mode = false,
        0x30 => { // Actor relative move fallback (7 bytes)
            for (0..7) |_| _ = readByte(f) orelse return false;
        },
        0x31 => { // Fork N parallel sub-fibers (`N` sub-scripts terminated by `0xFF 0xFE`, joined by `0x32`)
            const n = readByte(f) orelse return false;
            f.fork_remaining = n;
        },
        0x32 => {}, // Join parallel sub-fibers
        0x33 => { // Unconditional jump to `0xFF <label>`
            const target_label = readByte(f) orelse return false;
            jumpToLabel(f, target_label);
        },
        0x35 => { // Wait story flag (eq, idx, mask)
            const eq = readByte(f) orelse return false;
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            const set = (self.story[idx] & mask) != 0;
            if ((eq == 1 and !set) or (eq != 1 and set)) {
                f.pc -= 4;
                return false;
            }
        },
        0x36 => { // Wait local flag (eq, mask)
            const eq = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            const set = (self.local_flags & mask) != 0;
            if ((eq == 1 and !set) or (eq != 1 and set)) {
                f.pc -= 3;
                return false;
            }
        },
        0x39 => self.controls_locked = true,
        0x3A => self.controls_locked = false,
        0x3E => {
            const mode = readByte(f) orelse return self.holdParty(.formation);
            const cid = readByte(f) orelse return self.holdParty(.formation);
            const slots = input.party_slots orelse return self.holdParty(.formation);
            if (cid == 0 or cid >= 128) return self.holdParty(.formation);
            // Native misses return before compaction. No path recruits.
            if (std.mem.indexOfScalar(u8, &slots, cid) != null) {
                self.pending_party_change = .{ .before = slots, .operation = if (mode == 0) .{ .leave = cid } else .compact };
                return false;
            }
        },
        0x42 => { // Inn rest / full party heal (`SLUS_009.58 @ 0x800A1C4C`: 0 operands, 60-tick rest)
            self.pending_service = .{ .kind = .inn, .id = 0, .price_per_member = 0 };
            return false;
        },
        0x47, 0x54 => {
            const first = readByte(f) orelse return self.holdParty(.status);
            const second = readByte(f) orelse return self.holdParty(.status);
            const cid = if (op == 0x47) second else first;
            const mode = if (op == 0x47) first else second;
            if (self.character_status) |*s| {
                if (!s.write(cid, mode, input.party_slots)) return self.holdParty(.status);
            } else return self.holdParty(.status);
        },
        0x4B => return self.holdParty(.projection), // Field actor projection; no party member is added here.
        0x71 => {
            const slots = input.party_slots orelse return self.holdParty(.formation);
            self.pending_party_change = .{ .before = slots, .operation = .dismiss_non_hero };
            return false;
        },
        0x53 => { // 8009F75C; mode 2 is duel, selector F0 otherwise uses the staged callback
            const mode = readByte(f) orelse return false;
            const selector = readByte(f) orelse return false;
            self.pendBattle(room, f, opcode_pc, mode, selector);
            return false;
        },
        0x44 => { // Set actor tint/color (slot, mode, r, g, b) (`SLUS_009.58 @ 0x800A8D6C`)
            const slot = readByte(f) orelse return false;
            const mode = readByte(f) orelse return false;
            const r = readByte(f) orelse return false;
            const g = readByte(f) orelse return false;
            const b = readByte(f) orelse return false;
            if (slot < max_actors) {
                self.actors[slot].tint_mode = mode;
                self.actors[slot].tint_rgb = .{ r, g, b };
            }
        },
        0x45 => { // Field sound/state byte (`SLUS_009.58 @ 0x8009E920`: `GAME + 0x114D`)
            self.field_sound_param = readByte(f) orelse return false;
        },
        0x49 => { // Wait ticks
            const ticks = readByte(f) orelse return false;
            f.wait_ticks = ticks;
            return false;
        },
        0x4D, 0x5A => { // Actor pair stream (`slot`, pairs until `0x1E`)
            _ = readByte(f) orelse return false;
            var steps: usize = 0;
            while (steps < 64) : (steps += 1) {
                const b = readByte(f) orelse return false;
                if (b == 0x1E) break;
                _ = readByte(f) orelse return false;
            }
        },
        0x4E => { // Field portrait override byte
            _ = readByte(f) orelse return false;
        },
        0x4F => { // Aux flag OR
            const mask = readByte(f) orelse return false;
            self.aux_flags |= mask;
        },
        0x50 => { // Aux flag CLEAR
            const mask = readByte(f) orelse return false;
            if (mask == 0xFE) self.aux_flags = 0 else self.aux_flags &= ~mask;
        },
        0x51 => { // Wait aux flag (`eq`, `mask`)
            const eq = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            const set = (self.aux_flags & mask) != 0;
            if ((eq == 1 and !set) or (eq != 1 and set)) {
                f.pc -= 3;
                return false;
            }
        },
        0x48 => { // Actor emote/effect (`SLUS_009.58 @ 0x800A92E8`: mode, slot[, effect_id]; preset 7 mirrored)
            const mode = readByte(f) orelse return false;
            const slot = readByte(f) orelse return false;
            const effect_id: u8 = if (mode == 1) (readByte(f) orelse return false) else 0;
            if (slot < max_actors) {
                if (mode == 1) {
                    self.actors[slot].emote_id = effect_id;
                    self.actors[slot].emote_ticks = 45;
                    self.actors[slot].emote_mirrored = (effect_id == 7);
                } else if (mode == 0) {
                    self.actors[slot].emote_id = 0;
                    self.actors[slot].emote_ticks = 0;
                    self.actors[slot].emote_mirrored = false;
                }
            }
        },
        0x59 => { // Actor animation/pose (slot, mode[, val if mode == 2]) (`SLUS_009.58 @ 0x800A9B08`)
            const slot = readByte(f) orelse return false;
            const mode = readByte(f) orelse return false;
            const val: u8 = if (mode == 2) (readByte(f) orelse return false) else 0;
            if (slot < max_actors) {
                self.actors[slot].pose_mode = mode;
                self.actors[slot].pose_val = val;
            }
        },
        0x60 => { // Service/shop/inn call (`800a056c`): selector, 5 header bytes, tail_len, tail bytes
            const selector = readByte(f) orelse return false;
            for (0..5) |_| _ = readByte(f) orelse return false;
            const tail_len = readByte(f) orelse return false;
            for (0..tail_len) |_| _ = readByte(f) orelse return false;
            self.invalidatePartyOrigin();
            self.direct_quiet = false;
            if (region13ServiceKind(selector)) |k| {
                self.pending_service = .{
                    .kind = k,
                    .id = selector,
                    .price_per_member = if (selector == 19) 0 else 100,
                    .region = room.region,
                    .area = room.area,
                    .scene = room.scene_index,
                    .event = f.event_index,
                    .pc = @intCast(opcode_pc),
                };
                return false;
            }
        },
        0x61 => { // Chest/event flag OR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.event_flags[idx] |= mask;
        },
        0x62 => { // Chest/event flag CLEAR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.event_flags[idx] &= ~mask;
        },
        0x63 => { // Temp flag OR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.temp_flags[idx] |= mask;
        },
        0x64 => { // Temp flag CLEAR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.temp_flags[idx] &= ~mask;
        },
        0x65 => { // Screen/BGM control (`SLUS_009.58 @ 0x800A1DB4`: cmd, id)
            const cmd = readByte(f) orelse return false;
            const id = readByte(f) orelse return false;
            if (cmd == 0) {
                self.pending_bgm = id;
            } else if (cmd == 2) {
                self.pending_bgm = 0;
            }
        },
        0x68 => { // Actor layer/priority (3 bytes: mode, slot, val) (`SLUS_009.58 @ 0x800A8A04`)
            _ = readByte(f) orelse return false;
            const slot = readByte(f) orelse return false;
            const val = readByte(f) orelse return false;
            if (slot < max_actors) {
                self.actors[slot].layer_priority = val;
            }
        },
        0x73 => { // Legacy packet: preserves the previous width-only behavior.
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
        },
        0x1E => { // Overlay callback argument bytes (`b1`, `count`, `count` bytes)
            const cb_id = readByte(f) orelse return false;
            const count = readByte(f) orelse return false;
            var first_arg: u8 = 0;
            for (0..count) |i| {
                const b = readByte(f) orelse return false;
                if (i == 0) first_arg = b;
            }
            self.last_overlay_callback = .{ cb_id, first_arg };
            // Unified mid-game FMV callback convention: cb_id 0xF0 triggers CDROM/300_MOVI/<movie>.STR.
            if (input.live_services and cb_id == 0xF0 and count >= 1) {
                _ = self.requestMidGameMovie(first_arg);
            }
        },
        0x34 => { // Counted party formation placement (`SLUS_009.58 @ 0x800A8008`: count, count x 5 bytes)
            if (!input.live_services or self.portable_stages) {
                self.invalidatePartyOrigin();
                self.direct_quiet = false;
                f.active = false;
                return false;
            }
            const count = readByte(f) orelse return false;
            for (0..count) |i| {
                const slot_raw = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                const dir = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const slot: usize = if (slot_raw < max_actors) slot_raw else 1 + (i % 7);
                self.actors[slot].present = true;
                self.actors[slot].visible = true;
                self.actors[slot].x = @as(i32, hx) * 8;
                self.actors[slot].y = @as(i32, hy) * 8;
                self.actors[slot].facing = psxToDir(dir);
            }
        },
        0x41 => { // Live party placement (`SLUS_009.58 @ 0x800A80B0`: count, count x 5 bytes)
            if (!input.live_services or self.portable_stages) {
                self.direct_quiet = false;
                f.active = false;
                return false;
            }
            const count = readByte(f) orelse return false;
            for (0..count) |i| {
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const dir = readByte(f) orelse return false;
                const slot: usize = 1 + (i % 7);
                self.actors[slot].present = true;
                self.actors[slot].visible = true;
                self.actors[slot].x = @as(i32, hx) * 8;
                self.actors[slot].y = @as(i32, hy) * 8;
                self.actors[slot].facing = psxToDir(dir);
            }
        },
        0x1F => { // 800A0C6C..E30: stage a physical bank, not a camera scroll.
            const raw = [3]u8{ readByte(f) orelse return false, readByte(f) orelse return false, readByte(f) orelse return false };
            if (self.portable_stages) {
                const after = f.pc;
                f.pc = opcode_pc;
                const step = if (input.stage) |port| port.drive(port.owner, self, fiber_idx, opcode_pc, raw, f.stage_token) else StageStep{ .held = error.MissingS2StageHost };
                switch (step) {
                    .wait => |token| {
                        self.unsaved_stage = true;
                        f.stage_token = token;
                        f.stage_block = null;
                        return false;
                    },
                    .held => |e| {
                        f.stage_block = e;
                        return false;
                    },
                    .advance => {
                        if (raw[0] <= 2) self.staged_areas[@intFromBool(raw[0] != 0)] = .{ .region = raw[1], .area = raw[2] };
                        f.stage_token = null;
                        f.stage_block = null;
                        f.pc = after;
                    },
                }
            } else {
                if (raw[0] <= 2) self.staged_areas[@intFromBool(raw[0] != 0)] = .{ .region = raw[1], .area = raw[2] };
            }
        },
        0x20 => { // Staged area transfer (8009EC18..F13C)
            const mode = readByte(f) orelse return false;
            const scene = readByte(f) orelse return false;
            if (mode > 9) {
                f.active = false;
                return false;
            }
            const expanded = mode == 9 and scene != 0xFA;
            const hx: i32 = if (expanded) blk: {
                const h = readByte(f) orelse return false;
                const l = readByte(f) orelse return false;
                break :blk @as(i32, h) * 100 + l;
            } else @as(i32, readByte(f) orelse return false);
            const hy: i32 = if (expanded) blk: {
                const h = readByte(f) orelse return false;
                const l = readByte(f) orelse return false;
                break :blk @as(i32, h) * 100 + l;
            } else @as(i32, readByte(f) orelse return false);
            const target_area: ?@TypeOf(self.*).StagedArea = switch (mode) {
                0, 2, 9 => self.staged_areas[1],
                1, 3 => self.staged_areas[0],
                4...8 => .{ .region = room.region, .area = room.area },
                else => null,
            };
            if (target_area) |t| {
                if (self.resolveAreaWarp(t.region, t.area, scene, hx, hy)) |warp| {
                    self.pending_warp = warp;
                    f.active = false;
                    return false;
                }
            }
        },
        0x21 => { // Project party actors into slots 1..7 (`count`, `count` char IDs)
            const count = readByte(f) orelse return false;
            for (0..count) |pi| {
                const cid = readByte(f) orelse return false;
                if (pi < 7) {
                    var name: []const u8 = switch (cid) {
                        80 => "Jowy",
                        18 => "Nanami",
                        3 => "Viktor",
                        2 => "Flik",
                        else => "",
                    };
                    var sprite: ?field.Frame = null;
                    var portrait: ?field.Rect = null;
                    for (room.actors) |ra| {
                        if (ra.char_id == cid) {
                            if (ra.name.len > 0) name = ra.name;
                            sprite = ra.sprite;
                            portrait = ra.portrait;
                            break;
                        }
                    }
                    self.actors[1 + pi] = .{
                        .present = true,
                        .visible = false,
                        .slot = @intCast(1 + pi),
                        .char_id = cid,
                        .name = name,
                        .x = input.hero_x,
                        .y = input.hero_y,
                        .facing = input.hero_facing,
                        .sprite = sprite,
                        .portrait = portrait,
                    };
                }
            }
        },
        0x22 => { // Clear/hide projected party actors in slots 1..7
            for (self.actors[1..8]) |*a| {
                a.present = false;
                a.visible = false;
            }
        },
        0x26, 0x27, 0x3B, 0x40, 0x52, 0x58, 0x5F, 0x67, 0x6E, 0x6F => {},
        0x3F => {
            const count = readByte(f) orelse return false;
            for (0..count) |_| _ = readByte(f) orelse return false;
        },
        0x43 => {
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            const count = readByte(f) orelse return false;
            for (0..2 + 2 * @as(usize, count)) |_| _ = readByte(f) orelse return false;
        },
        0x4A, 0x57, 0x66, 0x6C, 0x79, 0x7A, 0x85 => {
            _ = readByte(f) orelse return false;
        },
        0x3D, 0x5B, 0x6B, 0x6D, 0x75, 0x7E, 0x82 => {
            for (0..2) |_| _ = readByte(f) orelse return false;
        },
        0x5D, 0x72, 0x7F => {
            for (0..3) |_| _ = readByte(f) orelse return false;
        },
        0x37, 0x5E, 0x77, 0x78 => {
            for (0..4) |_| _ = readByte(f) orelse return false;
        },
        0x74 => { // Relative character level scaling (`SLUS_009.58 @ 0x800A2310`: target_cid, ref_cid, sign, delta)
            const target_cid = readByte(f) orelse return false;
            const ref_cid = readByte(f) orelse return false;
            const sign_mode = readByte(f) orelse return false;
            const delta = readByte(f) orelse return false;
            if (input.live_services and !self.portable_stages and target_cid != 0 and ref_cid != 0) {
                self.pending_level_scale = .{
                    .target_cid = target_cid,
                    .ref_cid = ref_cid,
                    .subtract = sign_mode != 0,
                    .delta = delta,
                };
            }
        },
        0x55 => {
            _ = readByte(f) orelse return false;
            _ = readByte(f) orelse return false;
            const count = readByte(f) orelse return false;
            for (0..count) |_| _ = readByte(f) orelse return false;
        },
        0x56, 0x5C, 0x76 => {
            for (0..5) |_| _ = readByte(f) orelse return false;
        },
        0x38 => {
            for (0..7) |_| _ = readByte(f) orelse return false;
        },
        0x7B => { // Event timer control (`SLUS_009.58 @ 0x800A2430`: mode, slot[, delta])
            const mode = readByte(f) orelse return false;
            const slot = readByte(f) orelse return false;
            const delta: u8 = if (mode == 2 or mode == 3) (readByte(f) orelse return false) else 0;
            if (slot < self.timers.len) {
                switch (mode) {
                    0 => self.timers[slot] = .{ .active = true, .elapsed_sec = 0 },
                    1 => self.timers[slot] = .{ .active = false, .elapsed_sec = 0 },
                    2 => self.timers[slot].elapsed_sec +|= delta,
                    3 => self.timers[slot].elapsed_sec -|= delta,
                    else => {},
                }
            }
        },
        0x80 => {
            _ = readByte(f) orelse return false;
            const count = readByte(f) orelse return false;
            for (0..count) |_| _ = readByte(f) orelse return false;
        },
        0x81 => {
            const mode = readByte(f) orelse return false;
            const rem: usize = if (mode == 0) 3 else 2;
            for (0..rem) |_| _ = readByte(f) orelse return false;
        },
        0x6A => { // Copy actor XY (`SLUS_009.58 @ 0x800A4DFC`: src_slot, dst_slot)
            if (self.packet.actor_motion != null) {
                self.invalidatePartyOrigin();
                self.direct_quiet = false;
                f.active = false;
                return false;
            }
            const src_slot = readByte(f) orelse return false;
            const dst_slot = readByte(f) orelse return false;
            if (src_slot < max_actors and dst_slot < max_actors) {
                self.actors[dst_slot].x = self.actors[src_slot].x;
                self.actors[dst_slot].y = self.actors[src_slot].y;
            }
        },
        0x69 => { // Audio/SFX request (`SLUS_009.58 @ 0x800A1E80`: 3 bytes)
            if (input.live_services and !self.portable_stages) {
                const b0 = readByte(f) orelse return false;
                const b1 = readByte(f) orelse return false;
                const b2 = readByte(f) orelse return false;
                if (b0 != 0 or b2 != 0) self.pending_sfx = (@as(u16, b1) << 8) | b2;
            } else {
                // Unknown original audio/CD work must not leave an apparently
                // verified program bank. This does not acknowledge or perform
                // the audio request; preserve the existing unsupported stop.
                if (self.portable_stages) {
                    if (input.stage) |port| port.invalidate(port.owner, self);
                }
                f.active = false;
                return false;
            }
        },
        0x70, 0x86 => {
            const bound_script = self.current_room == room and f.event_index < room.events.len and
                std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex);
            const row = if (bound_script and self.packet.program_writes != null) program.lookup(self.packet.program_writes.?, room.room_id, f.event_index, opcode_pc) else null;
            if (row) |r| {
                if (r.apply(&self.program_args, f.script_hex, room.room_id, f.event_index, opcode_pc)) |_| {
                    f.pc = r.after();
                    self.party_args = self.partyArgSource(fiber_idx, r, input);
                    return true;
                } else |_| {}
            }
            if (input.live_services and !self.portable_stages) {
                const count = readByte(f) orelse return false;
                for (0..count) |_| _ = readByte(f) orelse return false;
                return true;
            }
            // Missing/corrupt/old/out-of-mode operands: do not advance
            // or publish any prefix; this is not a default-width opcode.
            f.pc = opcode_pc;
            self.program_hold = .unbound_write;
            return false;
        },
        0x46 => {
            if (input.live_services and !self.portable_stages) {
                const slot = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                self.invalidatePartyOrigin();
                self.direct_quiet = false;
                if (self.staged_areas[@intFromBool(slot != 0)]) |staged| {
                    if (staged.region == 13) if (region13ServiceKind(staged.area)) |k| {
                        self.pending_service = .{
                            .kind = k,
                            .id = staged.area,
                            .price_per_member = if (staged.area == 19) 0 else 100,
                            .region = room.region,
                            .area = room.area,
                            .scene = room.scene_index,
                            .event = f.event_index,
                            .pc = @intCast(opcode_pc),
                        };
                        return false;
                    };
                }
                return true;
            }
            // 800A0AC8 requests the *live* staged program. Argument
            // bytes are not a registration, completion, or party change.
            f.pc = opcode_pc;
            // A46's native +0B test precedes its operands. While a
            // stage issuer may still publish, yield only this fiber.
            if (self.portable_stages and (input.stage == null or !input.stage.?.ready(input.stage.?.owner, self))) {
                f.stage_block = error.AwaitingS2ProgramStage;
                return false;
            }
            f.stage_block = null;
            self.program_hold = .unbound_callback;
            self.program_caller = fiber_idx;
            if (self.party_args) |*s| {
                if ((s.phase == .written or s.phase == .next_frame) and s.fiber == fiber_idx and self.stillAdjacent(s.*)) {
                    s.phase = .at_call;
                } else self.expirePartyArgs();
            }
            // A request does not invoke the original overlay. Keep the
            // witness only for an authentic pending site with the staged
            // host; that host must still qualify the *resident worker*.
            if (!self.portable_stages or input.stage == null or self.pendingProgram() == null)
                self.invalidatePartyOrigin();
            return false;
        },
        0x7C => { // Area flag OR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.area_flags[idx] |= mask;
        },
        0x7D => { // Area flag CLEAR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            self.area_flags[idx] &= ~mask;
        },
        0x83 => { // Recruit flag OR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            if (idx < self.recruit_flags.len) self.recruit_flags[idx] |= mask;
        },
        0x84 => { // Recruit flag CLEAR
            const idx = readByte(f) orelse return false;
            const mask = readByte(f) orelse return false;
            if (idx < self.recruit_flags.len) self.recruit_flags[idx] &= ~mask;
        },
        else => {
            // 800A1128 and 800A1878 project/dispose scene actors;
            // 800A7B50/800A809C place scene records, not save +9465.
            // These dropped projections are not physical-roster facts.
            switch (op) {
                0x21, 0x22, 0x40, 0x41 => {},
                else => self.invalidatePartyOrigin(),
            }
            // Do not give a later direct worker a fabricated zero timer or
            // old high XY halves after a discarded actor/overlay callback.
            self.direct_quiet = false;
            // Unknown or area-specific auxiliary opcode: terminate this fiber cleanly
            // rather than desyncing or stalling the frame loop.
            f.active = false;
            return false;
        },
    }
    return true;
}
