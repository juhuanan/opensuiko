//! Scripted actor movement, speed, placement, and attached effect helpers for S2 events.
const std = @import("std");
const program = @import("s2_program_args");
const motion = @import("../s2_scripted_motion.zig");
const life = @import("../s2_actor_effect_lifecycle.zig");
const pose = @import("../s2_actor_effect_pose.zig");
const packet_mod = @import("packet.zig");
const types_mod = @import("types.zig");

const RoomEvents = packet_mod.RoomEvents;
const max_actors = packet_mod.max_actors;
const LiveActor = types_mod.LiveActor;
const ActorPort = types_mod.ActorPort;
const psxToDir = types_mod.psxToDir;
const paths = program.actor_paths;

/// A work lease names a physical field slot, not a combat/roster CID.
/// Old checkpoints do not establish that slots 1..7 are absent.
pub fn actorTarget(self: anytype, port: ActorPort, slot: u8) !?motion.Target {
    if (slot == 0) {
        if (port.hero.remaining != 0) return error.BusyS2FieldPlayer;
        return .{ .slot = slot, .x = &port.hero.x, .y = &port.hero.y, .facing = &port.hero.facing, .speed = &self.hero_speed, .hero = port.hero };
    }
    if (slot < 8) return if (self.reserved_single) null else error.UnboundS2ReservedActor;
    if (slot >= self.actors.len or !self.actors[slot].present or self.actors[slot].kind == null) return error.UnboundS2SceneActor;
    const a = &self.actors[slot];
    return .{ .slot = slot, .x = &a.x, .y = &a.y, .facing = &a.facing, .speed = &a.script_speed, .visible = a.visible };
}

/// A2B only stores one byte. Unlike a mover it neither acquires the
/// position/timer lease nor changes a cell which has already been armed.
fn writeActorSpeed(self: anytype, slot: u8, value: u8) !void {
    if (slot == 0) {
        self.hero_speed = value;
    } else if (slot < 8) {
        if (!self.reserved_single) return error.UnboundS2ReservedActor;
    } else {
        if (slot >= self.actors.len or !self.actors[slot].present or self.actors[slot].kind == null) return error.UnboundS2SceneActor;
        self.actors[slot].script_speed = value;
    }
}

fn checkDirectActor(self: anytype, slot: u8) !void {
    if (!self.direct_quiet) return error.UnboundS2DirectActorPrior;
    if (slot == 0) return;
    if (slot < 8 or slot >= max_actors) return error.UnboundS2DirectActorPrior;
    // 97880..97A98: a nonzero countdown runs before dispatch to idle
    // mode 0, 1 or 2. Even mode zero can start a new timer if +14&1.
    // Admit only source-backed, nonautonomous ordinary geometry flags.
    const flags = self.actors[slot].direct_flags orelse return error.UnboundS2DirectActorPrior;
    if (flags != 0 and flags != 2) return error.UnboundS2DirectActorPrior;
}

pub fn scriptedActor(self: anytype, room: *const RoomEvents, fiber_idx: u8, input: anytype) !bool {
    const f = &self.fibers[fiber_idx];
    const eid = f.child_of orelse f.event_index;
    if (eid >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[eid].script_hex)) return error.UnboundS2ActorSite;
    const rows = self.packet.actor_paths orelse return error.UnboundS2ActorSite;
    const site = if (f.actor_path) |p| held: {
        if (p.visit != self.room_visit) return error.UnboundS2ActorSite;
        // A live lease must still point INTO the one strictly rebound table.
        // Avoid searching every room's rows again on each 1/16-pixel tick.
        if (p.goal != null and !paths.owns(rows, p.site)) return error.UnboundS2ActorSite;
        break :held p.site;
    } else paths.lookup(rows, room.room_id, eid, f.pc) orelse return error.UnboundS2ActorSite;
    if (site.isCommand() and (self.current_room != room or self.packet.actor_motion == null or
        room.events[eid].script_hex.ptr != f.script_hex.ptr)) return error.UnboundS2ActorSite;
    if (!site.matches(f.script_hex, room.room_id, eid, f.pc)) return error.UnboundS2ActorSite;
    if (site.body == .fork) return self.stepNativeFork(room, fiber_idx, site);
    const port = input.actor_port orelse return error.UnboundS2ActorHost;
    const field_room = port.current(room) orelse return error.UnboundS2ActorRoom;
    const slot = site.slot orelse return error.UnboundS2ActorSite;
    if (site.body == .speed) {
        try writeActorSpeed(self, slot, site.body.speed);
        f.pc = site.after();
        return true;
    }
    if ((site.body == .absolute or site.body == .relative) and !self.direct_quiet) return error.UnboundS2DirectActorPrior;
    const target = (try actorTarget(self, port, slot)) orelse {
        f.pc = site.after(); // 800A4D78/4F00/6F04: a known inactive reserved slot.
        return true;
    };
    const kind: u8 = if (slot == 0) 1 else self.actors[slot].kind.?;
    if (kind != 1 and site.body != .place) {
        f.pc = site.after(); // 800A6F40..C4 skips complete aligned pairs.
        return true;
    }
    // Do not overwrite a different issuer's Q16 position, step timer or
    // heading with a guessed combination of simultaneous writers.
    for (&self.fibers, 0..) |*other, idx| {
        if (idx != fiber_idx and other.active and other.actor_path != null and other.actor_path.?.site.slot == site.slot)
            return error.BusyS2ActorOwner;
    }
    switch (site.body) {
        .place => |p| {
            const x = @as(i32, p.hx) * 8;
            const y = @as(i32, p.hy) * 8;
            // 800A4D88..4DEC writes high halves and clears low halves.
            // A02 does NOT ask whether the destination is walkable.
            // Scene rows stay in native overlay coordinates even offscreen:
            // a hidden actor can be staged outside the rendered background.
            // Journey's field hero, unlike that row, must fit its room.
            if (slot == 0 and (x >= field_room.width or y >= field_room.height)) return error.UnboundS2ActorPlacement;
            target.x.* = x;
            target.y.* = y;
            if (target.hero) |hero| hero.destination = .{ .x = x, .y = y };
        },
        .face => |d| {
            if (d > 3) return error.UnboundS2ActorFacing;
            target.facing.* = psxToDir(d);
        },
        .absolute, .relative => {
            if (f.fast_mode) return error.UnboundS2DirectActorCadence;
            try checkDirectActor(self, slot);
            if (f.actor_path == null) {
                // 800A5E20 / 800A61CC: allocation/target capture only.
                // The reference is a physical actor, not a character ID;
                // the native A30 does NOT skip an absent reference row.
                const goal = if (site.body == .absolute) motion.Goal.absolute(site.body.absolute) else goal: {
                    const rel = site.body.relative;
                    const anchor = (try actorTarget(self, port, rel.anchor)) orelse return error.UnboundS2ActorAnchor;
                    try checkDirectActor(self, rel.anchor);
                    break :goal try motion.Goal.relative(rel, anchor.x.*, anchor.y.*);
                };
                f.actor_path = .{ .visit = self.room_visit, .site = site, .goal = goal };
                return false;
            }
            if (!try f.actor_path.?.pumpDirect(target, field_room, room.actor_ground)) return false;
            f.actor_path = null;
        },
        .speed => unreachable,
        .path => {
            if (f.actor_path == null) f.actor_path = .{ .visit = self.room_visit, .site = site };
            if (!try f.actor_path.?.pump(target, field_room, room.actor_ground)) return false;
            f.actor_path = null;
        },
        .fork => unreachable,
    }
    f.pc = site.after();
    return true;
}

pub fn effectMaterial(self: anytype) ?*const program.effect_art.Material {
    const installed = self.effect_asset orelse return null;
    const source = if (self.packet.effect_art) |*m| m else return null;
    return if (installed.material == source) source else null;
}

fn effectKey(self: anytype, port: ActorPort, slot: u8) !life.Key {
    const room = self.current_room orelse return error.UnboundS2ActorRoom;
    if (port.current(room) == null or self.effect_hero_visible == null) return error.UnboundS2EffectActor;
    // Unlike A05, A48 dereferences the physical actor directly. Do not
    // consume a missing reserved actor or substitute a CID with that number.
    const owner = if (slot == 0) @intFromPtr(port.hero) else owner: {
        if (slot < 8 or slot >= self.actors.len) return error.UnboundS2EffectActor;
        const a = &self.actors[slot];
        // 80098364..390 and 80098750..7E8: native kind 2 draws
        // through its own main-body branch, then the SAME +4C attachment
        // as kinds 1/3. Other kinds do not enter that verified tail.
        const kind = a.kind orelse return error.UnboundS2EffectActor;
        if (!a.present or a.slot != slot or (kind != 1 and kind != 2 and kind != 3)) return error.UnboundS2EffectActor;
        break :owner @intFromPtr(a);
    };
    return .{ .visit = self.room_visit, .slot = slot, .owner = owner };
}

pub fn stepActorEffect(self: anytype, room: *const RoomEvents, fi: u8, input: anytype) !bool {
    const f = &self.fibers[fi];
    if (f.actor_hold != null) return false;
    const eid = f.child_of orelse f.event_index;
    if (self.current_room != room or self.packet.findRoom(room.room_id) != room or eid >= room.events.len or
        !std.mem.eql(u8, f.script_hex, room.events[eid].script_hex)) return error.UnboundS2ActorEffectSite;
    const rows = self.packet.actor_effects orelse return error.UnboundS2ActorEffectSite;
    const s = program.effects.lookup(rows, room.room_id, eid, f.pc) orelse return error.UnboundS2ActorEffectSite;
    if (!s.matches(f.script_hex, room.room_id, eid, f.pc)) return error.UnboundS2ActorEffectSite;
    if (s.family == .unsupported_mode or s.family == .unsupported_effect) return error.UnboundS2EffectOperands;
    const material = effectMaterial(self) orelse return error.UnboundS2EffectMaterial;
    const port = input.actor_port orelse return error.UnboundS2ActorHost;
    const key = try effectKey(self, port, s.slot);
    const e = &self.effects[s.slot];
    if (s.effect) |id| {
        if (!material.spriteEligible(id)) return error.UnboundS2EffectGeometry;
    }
    if (e.handle) |h| {
        if (e.owner != self or !std.meta.eql(key, h.key) or e.playback == null or e.playback.?.issued != h.issued) return error.StaleS2EffectOwner;
    } else if (e.playback != null or e.owner != null) return error.StaleS2EffectOwner;
    if (f.actor_effect == null) {
        for (&self.fibers, 0..) |*other, i| if (i != fi and other.active) {
            if (other.actor_effect) |w| if (w.visit == key.visit and w.op.key.slot == key.slot) return error.OverlappingS2ActorEffect;
        };
        if (self.effect_issue == std.math.maxInt(u64)) return error.ExhaustedS2EffectIssue;
        const op = try life.Op.init(key, s.mode, s.effect, self.effect_issue + 1);
        self.effect_issue = op.issued;
        f.actor_effect = .{ .visit = self.room_visit, .site = s, .op = op };
    }
    const w = &f.actor_effect.?;
    if (w.visit != key.visit or w.site != s or !std.meta.eql(w.op.key, key)) return error.StaleS2EffectOwner;
    // Any missing material/track must leave both the actor and issuing
    // fiber at their old states. The clock below is a separate field pass.
    var op = w.op;
    var handle = e.handle;
    const done = try op.step(&handle, true);
    if (e.handle == null and handle != null) {
        e.playback = try pose.Playback.init(material, handle.?.preset, handle.?.issued);
        e.owner = self;
    } else if (e.handle != null and handle == null) e.* = .{};
    e.handle = handle;
    w.op = op;
    if (done) {
        f.actor_effect = null;
        f.pc = s.after();
    }
    return done;
}

/// Resident visible-character pass (800982F0 → 80097FD0). The actual
/// motion step precedes this sample. A video redraw alone does not tick.
pub fn afterActorEffects(self: anytype, input: anytype) void {
    const material = effectMaterial(self) orelse return;
    if (self.pending_warp != null or self.pending_battle != null or self.pending_service != null or self.program_hold != null) return;
    const port = input.actor_port orelse return;
    const room = self.current_room orelse return;
    if (port.current(room) == null) return;
    for (&self.effects, 0..) |*e, i| {
        const h = e.handle orelse continue;
        const player = if (e.playback) |*p| p else continue;
        const key = effectKey(self, port, @intCast(i)) catch continue;
        if (e.owner != self or !std.meta.eql(h.key, key) or h.issued != player.issued) continue;
        const anchor: ?pose.Anchor = if (i == 0) hero: {
            if (self.effect_hero_visible != true) break :hero null;
            const p = port.hero.position(port.package);
            const x: i32 = @intFromFloat(@floor(p.x));
            const y: i32 = @intFromFloat(@floor(p.y));
            break :hero .{ .x = x, .y = y, .ground_y = y };
        } else npc: {
            const a = self.actors[i];
            break :npc if (a.visible) .{ .x = a.x, .y = a.y, .ground_y = actorGroundY(self, a) } else null;
        };
        player.advance(material, anchor) catch |err| {
            self.actor_hold = err;
        };
    }
}

/// Query already qualified, current sprite publication; no actor work,
/// animation, script PC or clock is mutated by observing the same frame.
pub fn effectPart(self: anytype, slot: u8, part: usize) !?pose.Draw {
    if (slot >= self.effects.len) return null;
    const e = &self.effects[slot];
    const h = e.handle orelse return null;
    const player = if (e.playback) |*p| p else return error.StaleS2EffectOwner;
    if (e.owner != self or self.current_room == null or h.key.visit != self.room_visit or h.key.slot != slot or h.issued != player.issued)
        return error.StaleS2EffectOwner;
    if (slot >= 8 and h.key.owner != @intFromPtr(&self.actors[slot])) return error.StaleS2EffectOwner;
    const material = effectMaterial(self) orelse return error.UnboundS2EffectMaterial;
    return player.draw(material, h, part);
}

pub fn afterScriptedActors(self: anytype, input: anytype) void {
    if (self.pending_warp != null or self.pending_battle != null or self.pending_service != null or self.program_hold != null) return;
    const port = input.actor_port orelse return;
    const room = self.current_room orelse return;
    if (port.current(room) == null) return;
    for (&self.fibers) |*f| {
        if (!f.active or f.actor_hold != null) continue;
        if (f.actor_path) |*p| {
            if (p.visit != self.room_visit or (p.goal != null and !self.direct_quiet)) continue;
            const who = (actorTarget(self, port, p.site.slot.?) catch continue) orelse continue;
            p.after(who);
        }
    }
}

pub fn actorGroundY(self: anytype, actor: LiveActor) i32 {
    for (&self.fibers) |*f| {
        if (!f.active) continue;
        if (f.actor_path) |*p| if (p.visit == self.room_visit and p.site.slot == actor.slot) {
            if (p.groundedY()) |y| return y;
        };
    }
    return actor.y;
}
