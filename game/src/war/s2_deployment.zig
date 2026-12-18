//! One executable, data-only deployment model for a native S2 war. This is
//! the S2 arm of war/scenarios.zon, not the S1 army or a war-session save.
//! Preparation borrows current campaign data; it never enrolls a character,
//! seeds randomness, writes to a save, or activates a tactical command.
const std = @import("std");
const identity = @import("content_identity");
const none: u8 = 0xff;

pub const Row = struct { coordinate_0: u8, coordinate_1: u8, status: u8, source_ids: [3]u8, selector: u8 };
pub const InitKind = enum { overlay_rows, overlay_rows_with_id8_filter, overlay_rows_with_save_inputs };
pub const StoryClear = struct { byte: u8, mask: u8 };
pub const Adjustment = struct { side: u8, slot: u8, field: u8, value: u8, if_story_clear: ?StoryClear = null };
pub const Seed = struct {
    init_kind: InitKind,
    deployment_offset: u32, // relative byte offset of the first 7-byte row in the selected overlay
    rows: [2][15]Row,
    after_rows: [2]?Adjustment,
};

pub const Cell = struct { x: u8, y: u8, status: u8, members: [3]u8 };
pub const Pool = [2][15]Cell;
pub const Assignments = [28]u8; // persisted 80D8 + (war_support_id - 16), not party membership

pub const Inputs = struct {
    // Borrow actual save+9E10 character status and story banks. Missing
    // legacy data is not a zero-filled page. The 44 original character IDs
    // all address the first 128 bytes of the existing CharacterStatus owner.
    status: ?*const [128]u8 = null,
    assignments: ?*const Assignments = null,
    story: ?[]const u8 = null,
    // If the original shared stream is unavailable, consume nothing beyond
    // the supplied observations; no local RNG, default seed or extra draw.
    draws: []const u15 = &.{},

    /// Borrow from an *already verified and extracted native payload*. This
    /// is not a card reader or checksum verifier. SAVE1/2 +4030 and BLOAD
    /// +1D78 copy exactly [80AE,9FFE). Ordinary Journey saves lacking the
    /// assignments field must not call this with a synthesized buffer.
    pub fn fromNativePayload(block: []const u8) ?Inputs {
        const first = 0x80ae;
        if (block.len != 0x9ffe - first) return null;
        return .{
            .assignments = block[0x80d8 - first ..][0..28],
            .status = block[0x9e10 - first ..][0..128],
            .story = block[0x9ed7 - first ..][0..256],
        };
    }
};
pub const Prepared = struct {
    first: Pool,
    second: Pool,
    // Ephemeral proposed writes; the supplied owner is never modified.
    assignment_writes: [28]?u8,
    draws_used: usize,
};
pub const Result = union(enum) {
    ready: Prepared,
    invalid_plan,
    missing_character_status,
    missing_saved_assignments,
    missing_story_byte: u8,
    unsupported_scratch_slot: u8,
    needs_shared_draw: struct { support: u8, draws_used: usize },
};

pub const Selection = struct { preferred: [28][2]u8, attribute_one: [44]bool };
pub const Plan = struct {
    units: Seed,
    character_ids: [44]u8,
    selection: ?Selection,

    // This validator also protects callers constructing a Plan directly,
    // independent of the producer's instruction-level verification.
    pub fn valid(p: *const Plan) bool {
        var present: [128]bool = @splat(false);
        for (p.character_ids) |cid| {
            if (cid >= present.len or present[cid]) return false;
            present[cid] = true;
        }
        if ((p.units.init_kind == .overlay_rows_with_save_inputs) != (p.selection != null)) return false;
        if (p.selection) |s| for (s.preferred) |pair| {
            if (pair[0] >= 16 or pair[1] >= 16) return false;
        };
        for (p.units.rows) |side| for (side) |row| for (row.source_ids) |id| {
            if (id >= 128 and id != none) return false; // negative native index other than the empty cell
        };
        for (p.units.after_rows, 0..) |opt, i| if (opt) |a| {
            if (a.side >= 2 or a.slot >= 15) return false;
            switch (a.field) {
                3, 4 => if (a.value != none or a.if_story_clear != null) return false,
                7 => if (a.value != 0 or a.if_story_clear == null or @popCount(a.if_story_clear.?.mask) != 1) return false,
                else => return false,
            }
            if (i == 1) if (p.units.after_rows[0]) |old| {
                if (a.side == old.side and a.slot == old.slot and a.field == old.field) return false;
            };
        };
        return true;
    }

    fn available(p: *const Plan, id: u8, flags: *const [128]u8) bool {
        if (id == none) return false;
        if (id >= p.character_ids.len) return true; // signed native ID in 44..127, incl. fixed opponents
        const b = flags[p.character_ids[id]];
        return b & 4 != 0 and b & (8 | 0x20 | 0x80) == 0;
    }

    fn pass(p: *const Plan, flags: *const [128]u8, saved: ?*const Assignments, story: ?[]const u8) Pool {
        var pool: Pool = undefined;
        for (p.units.rows, 0..) |rows, side| for (rows, 0..) |r, slot| {
            const cell = &pool[side][slot];
            cell.* = .{ .x = r.coordinate_0, .y = r.coordinate_1, .status = r.status, .members = r.source_ids };
            const m = &cell.members;
            switch (p.units.init_kind) {
                .overlay_rows, .overlay_rows_with_id8_filter => {
                    if (p.units.init_kind == .overlay_rows_with_id8_filter and m[0] == 8 and !p.available(8, flags)) {
                        m[0] = none;
                        cell.status = 0;
                    }
                    for (m[1..]) |*id| {
                        if (!p.available(id.*, flags)) id.* = none;
                    }
                },
                .overlay_rows_with_save_inputs => {
                    if (side != 0 or m[0] >= 16) continue; // native byte-for-byte path
                    m[1] = none;
                    m[2] = none;
                    if (m[0] == 3 and !p.available(3, flags)) m[0] = 12;
                    if (m[0] == 2 and !p.available(2, flags)) m[0] = 13;
                    if (!p.available(m[0], flags)) {
                        m[0] = none;
                        cell.status = 0;
                        continue;
                    }
                    var j: usize = 1;
                    for (saved.?.*, 16..) |assigned, id| {
                        if (assigned != m[0] or !p.available(@intCast(id), flags)) continue;
                        m[j] = @intCast(id);
                        j += 1;
                        if (j == 3) break;
                    }
                },
            }
        };
        for (p.units.after_rows) |maybe| {
            const a = maybe orelse continue;
            if (a.if_story_clear) |g| if (story.?[g.byte] & g.mask != 0) continue;
            const cell = &pool[a.side][a.slot];
            switch (a.field) {
                3, 4 => cell.members[a.field - 2] = a.value,
                7 => cell.status = a.value,
                else => unreachable, // checked by read()
            }
        }
        return pool;
    }

    pub fn project(p: *const Plan, in: Inputs) Result {
        if (!p.valid()) return .invalid_plan;
        const flags = in.status orelse return .missing_character_status;
        for (p.units.after_rows) |maybe| {
            if (maybe) |a| if (a.if_story_clear) |g| {
                if (in.story == null or g.byte >= in.story.?.len) return .{ .missing_story_byte = g.byte };
            };
        }
        // No owned assignments means UNKNOWN for all eleven late programs,
        // even if a particular supplied availability snapshot has no leader.
        if (p.selection != null and in.assignments == null) return .missing_saved_assignments;
        const first = p.pass(flags, in.assignments, in.story);
        var writes: [28]?u8 = @splat(null);
        var count: usize = 0;
        const rules = p.selection orelse {
            // Native hook returns immediately in the early variants. The
            // temp queues were filled with -1; the midpass writer skips all.
            return .{ .ready = .{ .first = first, .second = p.pass(flags, null, in.story), .assignment_writes = writes, .draws_used = 0 } };
        };
        var projected = in.assignments.?.*;
        // The native alloc is 42 bytes, but the visitor asks about *15*
        // rows. On this disc row 14 never copies a <44 ID. Refuse an
        // out-of-allocation write rather than enlarge the native table.
        var teams: [14][3]u8 = @splat(@splat(none));
        for (first[0], 0..) |r, slot| for (r.members, 0..) |id, k| {
            if (id >= 44) continue;
            if (slot >= teams.len) return .{ .unsupported_scratch_slot = @intCast(slot) };
            teams[slot][k] = id;
        };
        for (&projected, 0..) |*owner, index| {
            if (owner.* != none) continue;
            const id: u8 = @intCast(index + 16);
            const target = deterministicTeam(&teams, rules, index) orelse t: {
                for (teams) |team| {
                    if (canAdd(team)) break;
                } else continue; // native helper found no open cell; no draw
                while (count < in.draws.len) {
                    const selected: usize = @as(u32, in.draws[count]) * 14 / 32768;
                    count += 1;
                    if (canAdd(teams[selected])) break :t selected;
                }
                return .{ .needs_shared_draw = .{ .support = id, .draws_used = count } };
            };
            const team = &teams[target];
            owner.* = team[0];
            writes[index] = owner.*;
            team[if (team[1] == none) @as(usize, 1) else 2] = id;
        }
        return .{ .ready = .{ .first = first, .second = p.pass(flags, &projected, in.story), .assignment_writes = writes, .draws_used = count } };
    }
};

fn canAdd(t: [3]u8) bool {
    return t[0] != none and (t[1] == none or t[2] == none);
}
fn deterministicTeam(teams: *const [14][3]u8, s: Selection, index: usize) ?usize {
    for (s.preferred[index]) |wanted| {
        for (teams, 0..) |t, i| {
            if (t[0] != wanted) continue;
            if (canAdd(t)) return i;
            break; // the original preference lookup returns the FIRST match, even when full
        }
    }
    if (s.attribute_one[index + 16]) for (teams, 0..) |t, i| {
        if (!canAdd(t)) continue;
        for (t) |id| {
            if (id != none and s.attribute_one[id]) break;
        } else return i;
    };
    return null;
}

test "two ranking choices fall through to native attribute distribution, never a phantom team" {
    var rules: Selection = .{ .preferred = @splat(.{ 2, 3 }), .attribute_one = @splat(false) };
    var teams: [14][3]u8 = @splat(@splat(none));
    teams[0] = .{ 2, 18, 19 };
    teams[1] = .{ 2, none, none };
    teams[2] = .{ 3, 40, none };
    try std.testing.expectEqual(@as(?usize, 2), deterministicTeam(&teams, rules, 0));
    // Even though slot1 has the same first preference, the native lookup
    // only checks slot0 and then tries the second preferred ID.
    teams[2][2] = 41;
    try std.testing.expect(deterministicTeam(&teams, rules, 0) == null);
    rules.attribute_one[16] = true;
    rules.attribute_one[2] = true;
    teams[3] = .{ 5, 21, none };
    try std.testing.expectEqual(@as(?usize, 3), deterministicTeam(&teams, rules, 0));
    rules.attribute_one[21] = true;
    try std.testing.expect(deterministicTeam(&teams, rules, 0) == null);
}

pub const schema = "suikoden2-war-deployment/1";
pub const Hash = [64]u8;
/// Independent reconstruction of the canonical typed plans from SLUS_009.58
/// and all sixteen linked original extents. This revision admits precisely
/// those plans, even if a modified file and its package receipt agree.
pub const north_america_v1_deployment: Hash = "cb4d9d760f4e21e43953eb6ed1920bef14855a0044d697e595a003320ddd3958".*;
pub const Source = struct { lba: u32, byte_length: u32, sha256: Hash };
pub const Scenario = struct {
    selector: u8,
    program_path: []const u8,
    source: Source,
    plan: Plan,
};

/// The executable's selector 0 physically aliases 16; this revision has
/// sixteen authored programs and supplies no seventeenth campaign scenario.
pub fn programPath(selector: u8) ?[]const u8 {
    const paths = comptime blk: {
        var paths: [16][]const u8 = undefined;
        for (&paths, 1..) |*p, i| p.* = std.fmt.comptimePrint("CDROM/290_WAR/WAR_{d:0>2}.BIN", .{i});
        break :blk paths;
    };
    return if (selector >= 1 and selector <= paths.len) paths[selector - 1] else null;
}

// One provenance fingerprint of the exact North America v1 source set,
// independently checked against the ISO and the SLUS read/selector table.
// It identifies input media; it does not encode behavior or pick a plan.
const original_sources = "74a5a4b2a32ae978d2bf72fd21826f9b2cc70e2672a2d06ed7f5d80700cfd4b6";

pub const Packet = struct {
    schema: []const u8,
    executable_sha256: Hash,
    scenarios: [16]Scenario,
    content_sha256: Hash,

    pub fn scenario(p: *const Packet, selector: u8) ?*const Scenario {
        const path = programPath(selector) orelse return null;
        const row = &p.scenarios[selector - 1];
        return if (row.selector == selector and std.mem.eql(u8, path, row.program_path)) row else null;
    }

    fn checkSourcesInner(p: *const Packet, regional: bool) !void {
        if (!std.mem.eql(u8, p.schema, schema)) return error.InvalidS2WarSchema;
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        h.update(&p.executable_sha256);
        for (&p.scenarios, 1..) |*s, i| {
            if (p.scenario(@intCast(i)) == null) return error.InvalidS2WarSelector;
            const offset = s.plan.units.deployment_offset;
            if (!s.plan.valid() or offset > s.source.byte_length or s.source.byte_length - offset < 2 * 15 * 7)
                return error.InvalidS2WarPlan;
            var size_address: [9]u8 = undefined;
            size_address[0] = s.selector;
            std.mem.writeInt(u32, size_address[1..5], s.source.lba, .little);
            std.mem.writeInt(u32, size_address[5..9], s.source.byte_length, .little);
            h.update(&size_address);
            h.update(&s.source.sha256);
        }
        if (!regional and !std.mem.eql(u8, &std.fmt.bytesToHex(h.finalResult(), .lower), original_sources)) return error.UnrecognizedS2WarSource;
    }

    pub fn fromVerifiedPrograms(executable: Hash, scenarios: [16]Scenario) !Packet {
        var p: Packet = .{ .schema = schema, .executable_sha256 = executable, .scenarios = scenarios, .content_sha256 = undefined };
        try p.checkSourcesInner(false);
        p.content_sha256 = try p.contentHash();
        return p;
    }

    pub fn fromVerifiedProgramsRegional(executable: Hash, scenarios: [16]Scenario) !Packet {
        var p: Packet = .{ .schema = schema, .executable_sha256 = executable, .scenarios = scenarios, .content_sha256 = undefined };
        try p.checkSourcesInner(true);
        p.content_sha256 = try p.contentHash();
        return p;
    }

    fn contentHash(p: *const Packet) !Hash {
        return std.fmt.bytesToHex(try identity.digest(.{
            .schema = p.schema,
            .executable_sha256 = p.executable_sha256,
            .scenarios = &p.scenarios,
        }), .lower);
    }

    /// A packet must match its caller's *independent* package fingerprint,
    /// not just a digest the same wire data can redeclare. Old S2 packages
    /// have no verified war deployment stamp. They must not activate this arm.
    pub fn validate(p: *const Packet, expected: Hash) !void {
        try p.checkSourcesInner(false);
        if (!std.mem.eql(u8, &p.content_sha256, &expected) or !std.mem.eql(u8, &try p.contentHash(), &expected))
            return error.S2WarContentMismatch;
    }

    pub fn validateRegional(p: *const Packet, expected: Hash) !void {
        try p.checkSourcesInner(true);
        if (!std.mem.eql(u8, &p.content_sha256, &expected) or !std.mem.eql(u8, &try p.contentHash(), &expected))
            return error.S2WarContentMismatch;
    }

    /// Format fixed byte arrays as arrays (not opaque strings) for strict ZON
    /// round-trips. The caller decides whether to install the returned bytes.
    pub fn encode(p: *const Packet, allocator: std.mem.Allocator) ![]u8 {
        var out = std.Io.Writer.Allocating.init(allocator);
        errdefer out.deinit();
        try identity.writeZon(&out.writer, p.*);
        try out.writer.writeByte('\n');
        return out.toOwnedSlice();
    }
};

pub const Session = struct {
    pub const Unit = struct {
        active: bool = false,
        x: u8 = 0,
        y: u8 = 0,
        status: u8 = 0,
        hp: i16 = 0,
        max_hp: i16 = 0,
        attack: u16 = 0,
        defense: u16 = 0,
        members: [3]u8 = .{ none, none, none },
        leader_name: [16]u8 = @splat(0),
        leader_name_len: u8 = 0,

        pub fn name(self: *const Unit) []const u8 {
            return if (self.leader_name_len > 0) self.leader_name[0..self.leader_name_len] else "Unit";
        }
    };

    pub const Phase = enum { command, result };
    pub const Outcome = enum { side0_victory, side1_victory, forced_defeat };
    pub const Command = enum(u8) { advance = 0, hold = 1, charge = 2, retreat = 3 };
    pub const SessionInput = struct {
        up: bool = false,
        down: bool = false,
        left: bool = false,
        right: bool = false,
        confirm: bool = false,
        cancel: bool = false,
    };

    selector: u8,
    program_path: []const u8,
    units: [2][15]Unit = @splat(@splat(.{})),
    phase: Phase = .command,
    command_index: u8 = 0,
    turn: u16 = 1,
    rng_state: u32 = 1,
    outcome: ?Outcome = null,
    last_summary: [96]u8 = @splat(0),
    last_summary_len: u8 = 0,

    fn setUnitName(unit: *Unit, raw: []const u8) void {
        const n = @min(raw.len, unit.leader_name.len);
        @memcpy(unit.leader_name[0..n], raw[0..n]);
        unit.leader_name_len = @intCast(n);
    }

    fn setSummary(self: *Session, comptime fmt: []const u8, args: anytype) void {
        const slice = std.fmt.bufPrint(&self.last_summary, fmt, args) catch self.last_summary[0..];
        self.last_summary_len = @intCast(slice.len);
    }

    pub fn summary(self: *const Session) []const u8 {
        return self.last_summary[0..self.last_summary_len];
    }

    pub fn activeCount(self: *const Session, side: usize) usize {
        var count: usize = 0;
        for (self.units[side]) |u| if (u.active) {
            count += 1;
        };
        return count;
    }

    pub fn init(scenario: *const Scenario, inputs: Inputs, seed: u32, name_resolver: anytype) Session {
        var self = Session{
            .selector = scenario.selector,
            .program_path = scenario.program_path,
            .rng_state = if (seed == 0) 1 else seed,
        };
        const projected = switch (scenario.plan.project(inputs)) {
            .ready => |prep| prep.second,
            else => null,
        };
        for (0..2) |side| {
            for (0..15) |slot| {
                const cell: Cell = if (projected) |pool| pool[side][slot] else blk: {
                    const row = scenario.plan.units.rows[side][slot];
                    break :blk .{ .x = row.coordinate_0, .y = row.coordinate_1, .status = row.status, .members = row.source_ids };
                };
                if (cell.members[0] == none) continue;
                var subs: u16 = 0;
                if (cell.members[1] != none) subs += 1;
                if (cell.members[2] != none) subs += 1;
                var u = Unit{
                    .active = true,
                    .x = cell.x,
                    .y = cell.y,
                    .status = cell.status,
                    .hp = 3,
                    .max_hp = 3,
                    .attack = 8 + subs * 2,
                    .defense = 5 + subs,
                    .members = cell.members,
                };
                var resolved: ?[]const u8 = null;
                if (@TypeOf(name_resolver) != @TypeOf(null) and cell.members[0] < scenario.plan.character_ids.len) {
                    const cid = scenario.plan.character_ids[cell.members[0]];
                    resolved = name_resolver.resolve(cid);
                }
                setUnitName(&u, resolved orelse if (side == 0) "Allied Unit" else "Enemy Unit");
                self.units[side][slot] = u;
            }
            if (self.activeCount(side) == 0) {
                var fallback = Unit{
                    .active = true,
                    .x = if (side == 0) 4 else 10,
                    .y = 5,
                    .hp = 3,
                    .max_hp = 3,
                    .attack = 8,
                    .defense = 5,
                };
                setUnitName(&fallback, if (side == 0) "Allied Guard" else "Highland Guard");
                self.units[side][0] = fallback;
            }
        }
        self.setSummary("War battle ready ({d} Allied vs {d} Enemy).", .{ self.activeCount(0), self.activeCount(1) });
        return self;
    }

    pub fn initFallback(selector: u8, seed: u32) Session {
        var self = Session{
            .selector = selector,
            .program_path = programPath(selector) orelse "CDROM/290_WAR/WAR_01.BIN",
            .rng_state = if (seed == 0) 1 else seed,
        };
        for (0..3) |i| {
            var allied = Unit{ .active = true, .x = 3, .y = @intCast(3 + i * 2), .hp = 3, .max_hp = 3, .attack = 9, .defense = 5 };
            setUnitName(&allied, "Allied Squad");
            self.units[0][i] = allied;
            var enemy = Unit{ .active = true, .x = 9, .y = @intCast(3 + i * 2), .hp = 3, .max_hp = 3, .attack = 8, .defense = 5 };
            setUnitName(&enemy, "Enemy Squad");
            self.units[1][i] = enemy;
        }
        self.setSummary("Tactical engagement ready (3 Allied vs 3 Enemy).", .{});
        return self;
    }

    fn nextRand(self: *Session) u32 {
        self.rng_state = self.rng_state *% 1103515245 +% 12345;
        return (self.rng_state >> 16) & 0x7fff;
    }

    fn moveToward(u: *Unit, target: Unit) void {
        if (u.x < target.x) u.x += 1 else if (u.x > target.x) u.x -= 1;
        if (u.y < target.y) u.y += 1 else if (u.y > target.y) u.y -= 1;
    }

    fn nearestOpponent(self: *const Session, side: usize, u: Unit) ?usize {
        const opp = 1 - side;
        var best: ?usize = null;
        var best_dist: u32 = std.math.maxInt(u32);
        for (self.units[opp], 0..) |cand, i| {
            if (!cand.active) continue;
            const dx = @abs(@as(i32, u.x) - @as(i32, cand.x));
            const dy = @abs(@as(i32, u.y) - @as(i32, cand.y));
            const dist: u32 = @intCast(dx + dy);
            if (dist < best_dist) {
                best_dist = dist;
                best = i;
            }
        }
        return best;
    }

    pub fn update(self: *Session, input: SessionInput) void {
        if (self.phase != .command) return;
        if (input.up) {
            self.command_index = (self.command_index + 3) % 4;
            return;
        }
        if (input.down) {
            self.command_index = (self.command_index + 1) % 4;
            return;
        }
        if (!input.confirm) return;

        const cmd: Command = @fromBackingInt(@intCast(self.command_index));
        if (cmd == .retreat) {
            self.outcome = .forced_defeat;
            self.phase = .result;
            self.setSummary("Allied army ordered to retreat.", .{});
            return;
        }

        const atk_bonus: i32 = if (cmd == .charge) 2 else 0;
        const def_mod: i32 = if (cmd == .hold) 3 else if (cmd == .charge) -2 else 0;

        // Movement step for active units (Hold maintains Allied positions).
        for (0..2) |side| {
            if (side == 0 and cmd == .hold) continue;
            for (&self.units[side]) |*u| {
                if (!u.active) continue;
                const ti = self.nearestOpponent(side, u.*) orelse break;
                const opp_u = self.units[1 - side][ti];
                const dx = @abs(@as(i32, u.x) - @as(i32, opp_u.x));
                const dy = @abs(@as(i32, u.y) - @as(i32, opp_u.y));
                if (dx + dy > 1) moveToward(u, opp_u);
            }
        }

        // Resolve engagements between adjacent units (or force vanguard clash if ranged).
        var allied_hits: u16 = 0;
        var enemy_hits: u16 = 0;
        for (&self.units[0]) |*au| {
            if (!au.active) continue;
            const ei = self.nearestOpponent(0, au.*) orelse break;
            const eu = &self.units[1][ei];
            const dist = @abs(@as(i32, au.x) - @as(i32, eu.x)) + @abs(@as(i32, au.y) - @as(i32, eu.y));
            if (dist <= 2 or cmd == .charge) {
                const a_dmg: i16 = if (@as(i32, au.attack) + atk_bonus + @as(i32, @intCast(self.nextRand() % 3)) > @as(i32, eu.defense)) 2 else 1;
                eu.hp -= a_dmg;
                allied_hits += 1;
                if (eu.hp <= 0) {
                    eu.hp = 0;
                    eu.active = false;
                } else {
                    const eff_def = @max(@as(i32, 0), @as(i32, au.defense) + def_mod);
                    const e_dmg: i16 = if (@as(i32, eu.attack) + @as(i32, @intCast(self.nextRand() % 2)) > eff_def + 2) 1 else 0;
                    au.hp -= e_dmg;
                    if (e_dmg > 0) enemy_hits += 1;
                    if (au.hp <= 0) {
                        au.hp = 0;
                        au.active = false;
                    }
                }
            }
        }

        const allies = self.activeCount(0);
        const enemies = self.activeCount(1);
        if (enemies == 0) {
            self.outcome = .side0_victory;
            self.phase = .result;
            self.setSummary("Turn {d}: Victory! All enemy units routed.", .{self.turn});
        } else if (allies == 0) {
            self.outcome = .side1_victory;
            self.phase = .result;
            self.setSummary("Turn {d}: Defeat. Allied army overwhelmed.", .{self.turn});
        } else {
            self.setSummary("Turn {d}: {s} ({d} vs {d}, hits {d}/{d}).", .{
                self.turn,
                @tagName(cmd),
                allies,
                enemies,
                allied_hits,
                enemy_hits,
            });
            self.turn +|= 1;
        }
    }
};

fn testScenario(selector: u8) Scenario {
    var rows: [2][15]Row = @splat(@splat(.{ .coordinate_0 = 0, .coordinate_1 = 0, .status = 0, .source_ids = .{ none, none, none }, .selector = 0 }));
    rows[0][0] = .{ .coordinate_0 = 2, .coordinate_1 = 2, .status = 1, .source_ids = .{ 0, 19, none }, .selector = 0 };
    rows[0][1] = .{ .coordinate_0 = 2, .coordinate_1 = 4, .status = 1, .source_ids = .{ 1, 17, none }, .selector = 0 };
    rows[1][0] = .{ .coordinate_0 = 6, .coordinate_1 = 2, .status = 1, .source_ids = .{ 61, none, none }, .selector = 0 };
    var ids: [44]u8 = undefined;
    for (&ids, 0..) |*c, i| c.* = @intCast(i);
    return .{
        .selector = selector,
        .program_path = programPath(selector) orelse "CDROM/290_WAR/WAR_01.BIN",
        .source = .{ .lba = 0, .byte_length = 0, .sha256 = @splat('0') },
        .plan = .{
            .units = .{ .init_kind = .overlay_rows, .deployment_offset = 0, .rows = rows, .after_rows = .{ null, null } },
            .character_ids = ids,
            .selection = null,
        },
    };
}

test "s2_deployment Session projects units and reaches victory or retreat" {
    const scen = testScenario(1);
    var status_bytes: [128]u8 = @splat(0);
    status_bytes[0] = 4;
    status_bytes[1] = 4;
    var ses = Session.init(&scen, .{ .status = &status_bytes }, 7, null);
    try std.testing.expectEqual(@as(usize, 2), ses.activeCount(0));
    try std.testing.expectEqual(@as(usize, 1), ses.activeCount(1));

    var turns: usize = 0;
    while (ses.phase == .command and turns < 32) : (turns += 1) {
        ses.update(.{ .confirm = true });
    }
    try std.testing.expectEqual(Session.Phase.result, ses.phase);
    try std.testing.expectEqual(Session.Outcome.side0_victory, ses.outcome.?);

    var retreat_ses = Session.initFallback(1, 3);
    retreat_ses.update(.{ .up = true }); // wraps 0 -> 3 (retreat)
    retreat_ses.update(.{ .confirm = true });
    try std.testing.expectEqual(Session.Outcome.forced_defeat, retreat_ses.outcome.?);
}
