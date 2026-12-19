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

    pub fn validateModified(p: *const Packet) !void {
        try p.checkSourcesInner(true);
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
    pub const grid_w: usize = 15;
    pub const grid_h: usize = 12;

    pub const Terrain = enum(u8) {
        plains = 0,
        forest = 1,
        hill = 2,
        fortress = 3,
        river = 4,
        bridge = 5,

        pub fn label(self: Terrain) []const u8 {
            return switch (self) {
                .plains => "Plains",
                .forest => "Forest (+2 DEF)",
                .hill => "Hill (+1 ATK/DEF)",
                .fortress => "Fort (+3 DEF, Heal)",
                .river => "River (Impassable)",
                .bridge => "Bridge",
            };
        }

        pub fn moveCost(self: Terrain) u8 {
            return switch (self) {
                .plains, .bridge, .fortress => 1,
                .forest, .hill => 2,
                .river => 99,
            };
        }

        pub fn defBonus(self: Terrain) i32 {
            return switch (self) {
                .forest => 2,
                .hill => 1,
                .fortress => 3,
                else => 0,
            };
        }

        pub fn atkBonus(self: Terrain) i32 {
            return if (self == .hill) 1 else 0;
        }
    };

    pub const UnitClass = enum(u8) {
        infantry = 0,
        cavalry = 1,
        archer = 2,
        mage = 3,

        pub fn shortTag(self: UnitClass) []const u8 {
            return switch (self) {
                .infantry => "INF",
                .cavalry => "CAV",
                .archer => "ARC",
                .mage => "MAG",
            };
        }

        pub fn moveRange(self: UnitClass) u8 {
            return switch (self) {
                .cavalry => 5,
                .infantry, .archer, .mage => 3,
            };
        }

        pub fn attackRange(self: UnitClass) u8 {
            return switch (self) {
                .archer, .mage => 2,
                .infantry, .cavalry => 1,
            };
        }
    };

    pub const WarSkill = enum(u8) {
        fire_spears = 0,
        lightning = 1,
        heal_aura = 2,
        cavalry_charge = 3,
        shield_wall = 4,

        pub fn label(self: WarSkill) []const u8 {
            return switch (self) {
                .fire_spears => "Fire Spears",
                .lightning => "Lightning",
                .heal_aura => "Heal Aura",
                .cavalry_charge => "Cavalry Rush",
                .shield_wall => "Shield Wall",
            };
        }
    };

    pub const Unit = struct {
        active: bool = false,
        x: u8 = 0,
        y: u8 = 0,
        status: u8 = 0,
        hp: i16 = 0,
        max_hp: i16 = 0,
        attack: u16 = 0,
        defense: u16 = 0,
        unit_class: UnitClass = .infantry,
        skill: WarSkill = .shield_wall,
        skill_uses: u8 = 2,
        acted: bool = false,
        defending: bool = false,
        members: [3]u8 = .{ none, none, none },
        leader_name: [16]u8 = @splat(0),
        leader_name_len: u8 = 0,

        pub fn name(self: *const Unit) []const u8 {
            return if (self.leader_name_len > 0) self.leader_name[0..self.leader_name_len] else "Unit";
        }
    };

    pub const Phase = enum { command, unit_select, unit_move, unit_action, result };
    pub const Outcome = enum { side0_victory, side1_victory, forced_defeat };
    pub const Command = enum(u8) { advance = 0, tactical = 1, war_skill = 2, retreat = 3 };
    pub const UnitAction = enum(u8) { attack = 0, skill = 1, wait = 2, end_turn = 3 };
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
    terrain: [grid_h][grid_w]Terrain = @splat(@splat(.plains)),
    units: [2][15]Unit = @splat(@splat(.{})),
    phase: Phase = .command,
    command_index: u8 = 0,
    unit_action_index: u8 = 0,
    cursor_x: u8 = 4,
    cursor_y: u8 = 5,
    selected_unit: ?usize = null,
    origin_x: u8 = 0,
    origin_y: u8 = 0,
    turn: u16 = 1,
    rng_state: u32 = 1,
    outcome: ?Outcome = null,
    last_summary: [96]u8 = @splat(0),
    last_summary_len: u8 = 0,

    fn populateTerrain(self: *Session) void {
        // Generate authentic scenario-keyed terrain with forests, hills, forts, and river bridges.
        self.terrain = @splat(@splat(.plains));
        const has_river = (self.selector % 3) != 0;
        const river_col: usize = 7 + (self.selector % 2);
        for (0..grid_h) |y| {
            for (0..grid_w) |x| {
                const h = (x * 31 +% y * 17 +% @as(usize, self.selector) * 13) % 23;
                if (has_river and x == river_col) {
                    self.terrain[y][x] = if (y == 3 or y == 8) .bridge else .river;
                } else if ((x == 1 and y == 5) or (x == 13 and y == 5)) {
                    self.terrain[y][x] = .fortress;
                } else if (h < 4) {
                    self.terrain[y][x] = .forest;
                } else if (h == 4 or h == 5) {
                    self.terrain[y][x] = .hill;
                }
            }
        }
    }

    fn assignUnitArchetype(u: *Unit, slot: usize) void {
        const key: usize = (@as(usize, u.members[0]) +% slot) % 4;
        u.unit_class = switch (key) {
            0 => .infantry,
            1 => .cavalry,
            2 => .archer,
            else => .mage,
        };
        u.skill = switch (u.unit_class) {
            .infantry => .shield_wall,
            .cavalry => .cavalry_charge,
            .archer => .fire_spears,
            .mage => if ((slot & 1) == 0) .lightning else .heal_aura,
        };
        u.skill_uses = 2;
    }

    pub fn terrainAt(self: *const Session, x: u8, y: u8) Terrain {
        if (x >= grid_w or y >= grid_h) return .plains;
        return self.terrain[y][x];
    }

    pub fn unitAt(self: *const Session, side: usize, x: u8, y: u8) ?usize {
        for (self.units[side], 0..) |u, idx| {
            if (u.active and u.x == x and u.y == y) return idx;
        }
        return null;
    }

    pub fn canReachTile(self: *const Session, unit_idx: usize, tx: u8, ty: u8) bool {
        if (tx >= grid_w or ty >= grid_h) return false;
        const u = self.units[0][unit_idx];
        if (!u.active) return false;
        if (tx == u.x and ty == u.y) return true;
        if (self.terrain[ty][tx].moveCost() >= 99) return false;
        if (self.unitAt(0, tx, ty) != null or self.unitAt(1, tx, ty) != null) return false;
        // BFS with movement budget respecting forest/hill terrain costs.
        var best: [grid_h][grid_w]u8 = @splat(@splat(255));
        const budget = u.unit_class.moveRange();
        best[u.y][u.x] = 0;
        var qx: [grid_w * grid_h]u8 = undefined;
        var qy: [grid_w * grid_h]u8 = undefined;
        var head: usize = 0;
        var tail: usize = 0;
        qx[tail] = u.x;
        qy[tail] = u.y;
        tail += 1;
        const dirs = [_][2]i8{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 } };
        while (head < tail) : (head += 1) {
            const cx = qx[head];
            const cy = qy[head];
            const cur_cost = best[cy][cx];
            for (dirs) |d| {
                const nx_i = @as(i16, cx) + d[0];
                const ny_i = @as(i16, cy) + d[1];
                if (nx_i < 0 or ny_i < 0 or nx_i >= grid_w or ny_i >= grid_h) continue;
                const nx: u8 = @intCast(nx_i);
                const ny: u8 = @intCast(ny_i);
                const step_cost = self.terrain[ny][nx].moveCost();
                if (step_cost >= 99) continue;
                if (self.unitAt(1, nx, ny) != null) continue;
                const next_cost = cur_cost +| step_cost;
                if (next_cost <= budget and next_cost < best[ny][nx]) {
                    best[ny][nx] = next_cost;
                    qx[tail] = nx;
                    qy[tail] = ny;
                    tail += 1;
                }
            }
        }
        return best[ty][tx] <= budget;
    }

    pub fn inAttackRange(u: Unit, target: Unit) bool {
        const dx = @abs(@as(i32, u.x) - @as(i32, target.x));
        const dy = @abs(@as(i32, u.y) - @as(i32, target.y));
        const dist = dx + dy;
        return dist >= 1 and dist <= u.unit_class.attackRange();
    }

    fn snapOffRiver(self: *const Session, x: u8, y: u8) struct { x: u8, y: u8 } {
        const cx: u8 = @min(@as(u8, grid_w - 1), x);
        const cy: u8 = @min(@as(u8, grid_h - 1), y);
        if (self.terrain[cy][cx] != .river) return .{ .x = cx, .y = cy };
        if (cx > 0 and self.terrain[cy][cx - 1] != .river) return .{ .x = cx - 1, .y = cy };
        if (cx + 1 < grid_w and self.terrain[cy][cx + 1] != .river) return .{ .x = cx + 1, .y = cy };
        return .{ .x = cx, .y = 3 };
    }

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
        self.populateTerrain();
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
                const pos = self.snapOffRiver(cell.x, cell.y);
                var u = Unit{
                    .active = true,
                    .x = pos.x,
                    .y = pos.y,
                    .status = cell.status,
                    .hp = 3,
                    .max_hp = 3,
                    .attack = 8 + subs * 2,
                    .defense = 5 + subs,
                    .members = cell.members,
                };
                assignUnitArchetype(&u, slot);
                var resolved: ?[]const u8 = null;
                if (@TypeOf(name_resolver) != @TypeOf(null) and cell.members[0] < scenario.plan.character_ids.len) {
                    const cid = scenario.plan.character_ids[cell.members[0]];
                    resolved = name_resolver.resolve(cid);
                }
                setUnitName(&u, resolved orelse if (side == 0) "Allied Unit" else "Enemy Unit");
                self.units[side][slot] = u;
            }
            if (self.activeCount(side) == 0) {
                const pos = self.snapOffRiver(if (side == 0) 4 else 10, 5);
                var fallback = Unit{
                    .active = true,
                    .x = pos.x,
                    .y = pos.y,
                    .hp = 3,
                    .max_hp = 3,
                    .attack = 8,
                    .defense = 5,
                };
                assignUnitArchetype(&fallback, 0);
                setUnitName(&fallback, if (side == 0) "Allied Guard" else "Highland Guard");
                self.units[side][0] = fallback;
            }
        }
        for (self.units[0]) |u| {
            if (u.active) {
                self.cursor_x = u.x;
                self.cursor_y = u.y;
                break;
            }
        }
        self.setSummary("War battle ready ({d} Allied vs {d} Enemy). Select Tactical Unit or Advance.", .{ self.activeCount(0), self.activeCount(1) });
        return self;
    }

    pub fn initFallback(selector: u8, seed: u32) Session {
        var self = Session{
            .selector = selector,
            .program_path = programPath(selector) orelse "CDROM/290_WAR/WAR_01.BIN",
            .rng_state = if (seed == 0) 1 else seed,
        };
        self.populateTerrain();
        const allied_names = [_][]const u8{ "Riou", "Viktor", "Flik", "Luc" };
        const enemy_names = [_][]const u8{ "Solon", "Rowd", "Culgan", "Seed" };
        for (0..4) |i| {
            const ap = self.snapOffRiver(3, @intCast(2 + i * 2));
            var allied = Unit{ .active = true, .x = ap.x, .y = ap.y, .hp = 3, .max_hp = 3, .attack = 9, .defense = 5 };
            assignUnitArchetype(&allied, i);
            setUnitName(&allied, allied_names[i]);
            self.units[0][i] = allied;

            const ep = self.snapOffRiver(11, @intCast(2 + i * 2));
            var enemy = Unit{ .active = true, .x = ep.x, .y = ep.y, .hp = 3, .max_hp = 3, .attack = 8, .defense = 5 };
            assignUnitArchetype(&enemy, i);
            setUnitName(&enemy, enemy_names[i]);
            self.units[1][i] = enemy;
        }
        self.cursor_x = self.units[0][0].x;
        self.cursor_y = self.units[0][0].y;
        self.setSummary("Tactical engagement ready (4 Allied vs 4 Enemy).", .{});
        return self;
    }

    fn nextRand(self: *Session) u32 {
        self.rng_state = self.rng_state *% 1103515245 +% 12345;
        return (self.rng_state >> 16) & 0x7fff;
    }

    fn moveTowardSafe(self: *const Session, u: *Unit, target: Unit) void {
        const steps: u8 = if (u.unit_class == .cavalry) 2 else 1;
        for (0..steps) |_| {
            var nx = u.x;
            var ny = u.y;
            if (u.x < target.x and u.x + 1 < grid_w) nx += 1 else if (u.x > target.x) nx -= 1;
            if (u.y < target.y and u.y + 1 < grid_h) ny += 1 else if (u.y > target.y) ny -= 1;
            if (self.terrain[ny][nx] != .river and (nx != target.x or ny != target.y)) {
                u.x = nx;
                u.y = ny;
            } else if (u.y < 3) {
                u.y += 1;
            } else if (u.y > 3 and u.y < 8) {
                u.y -= 1;
            } else if (u.y > 8) {
                u.y -= 1;
            }
        }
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

    fn resolveClash(self: *Session, atk_side: usize, atk_idx: usize, def_idx: usize, bonus_atk: i32, allow_counter: bool) struct { dmg: i16, counter_dmg: i16 } {
        const def_side = 1 - atk_side;
        const au = &self.units[atk_side][atk_idx];
        const du = &self.units[def_side][def_idx];
        const a_ter = self.terrainAt(au.x, au.y);
        const d_ter = self.terrainAt(du.x, du.y);

        // Flanking bonus: +2 ATK if another friendly unit is adjacent to target.
        var flank_bonus: i32 = 0;
        for (self.units[atk_side], 0..) |ally, ai| {
            if (ai == atk_idx or !ally.active) continue;
            const d = @abs(@as(i32, ally.x) - @as(i32, du.x)) + @abs(@as(i32, ally.y) - @as(i32, du.y));
            if (d <= 1) {
                flank_bonus = 2;
                break;
            }
        }

        const eff_atk = @as(i32, au.attack) + bonus_atk + a_ter.atkBonus() + flank_bonus + @as(i32, @intCast(self.nextRand() % 3));
        const eff_def = @as(i32, du.defense) + d_ter.defBonus() + (if (du.defending) @as(i32, 3) else 0);
        const dmg: i16 = if (eff_atk > eff_def + 1) 2 else 1;
        du.hp -= dmg;
        if (du.hp <= 0) {
            du.hp = 0;
            du.active = false;
            return .{ .dmg = dmg, .counter_dmg = 0 };
        }

        // Ranged archers/mages attacking from distance 2 take zero melee counterattack!
        const dist = @abs(@as(i32, au.x) - @as(i32, du.x)) + @abs(@as(i32, au.y) - @as(i32, du.y));
        if (!allow_counter or dist > du.unit_class.attackRange()) {
            return .{ .dmg = dmg, .counter_dmg = 0 };
        }
        const c_atk = @as(i32, du.attack) + d_ter.atkBonus() + @as(i32, @intCast(self.nextRand() % 2));
        const c_def = @as(i32, au.defense) + a_ter.defBonus() + (if (au.defending) @as(i32, 3) else 0);
        const cdmg: i16 = if (c_atk > c_def + 2) 1 else 0;
        au.hp -= cdmg;
        if (au.hp <= 0) {
            au.hp = 0;
            au.active = false;
        }
        return .{ .dmg = dmg, .counter_dmg = cdmg };
    }

    fn executeWarSkill(self: *Session, unit_idx: usize) bool {
        const u = &self.units[0][unit_idx];
        if (!u.active or u.skill_uses == 0) return false;
        u.skill_uses -= 1;
        u.acted = true;
        switch (u.skill) {
            .heal_aura => {
                var healed: u8 = 0;
                for (&self.units[0]) |*ally| {
                    if (!ally.active) continue;
                    const d = @abs(@as(i32, ally.x) - @as(i32, u.x)) + @abs(@as(i32, ally.y) - @as(i32, u.y));
                    if (d <= 2 and ally.hp < ally.max_hp) {
                        ally.hp = @min(ally.max_hp, ally.hp + 1);
                        healed += 1;
                    }
                }
                self.setSummary("{s} cast Heal Aura ({d} units restored)!", .{ u.name(), healed });
            },
            .shield_wall => {
                u.defending = true;
                self.setSummary("{s} raised Shield Wall (+3 DEF)!", .{u.name()});
            },
            .fire_spears, .lightning, .cavalry_charge => {
                const bonus: i32 = if (u.skill == .lightning) 5 else 3;
                if (self.nearestOpponent(0, u.*)) |ei| {
                    const hit = self.resolveClash(0, unit_idx, ei, bonus, false);
                    self.setSummary("{s} used {s} ({d} dmg)!", .{ u.name(), u.skill.label(), hit.dmg });
                } else {
                    self.setSummary("{s} readied {s}!", .{ u.name(), u.skill.label() });
                }
            },
        }
        return true;
    }

    fn checkVictory(self: *Session) bool {
        const allies = self.activeCount(0);
        const enemies = self.activeCount(1);
        if (enemies == 0) {
            self.outcome = .side0_victory;
            self.phase = .result;
            self.setSummary("Turn {d}: Victory! All enemy units routed.", .{self.turn});
            return true;
        }
        if (allies == 0) {
            self.outcome = .side1_victory;
            self.phase = .result;
            self.setSummary("Turn {d}: Defeat. Allied army overwhelmed.", .{self.turn});
            return true;
        }
        return false;
    }

    fn runEnemyPhase(self: *Session) void {
        var enemy_hits: u16 = 0;
        for (&self.units[1], 0..) |*eu, ei| {
            if (!eu.active) continue;
            // Fortress heal at turn boundary.
            if (self.terrainAt(eu.x, eu.y) == .fortress and eu.hp < eu.max_hp) eu.hp += 1;
            const ai = self.nearestOpponent(1, eu.*) orelse break;
            const au = self.units[0][ai];
            if (!inAttackRange(eu.*, au)) {
                self.moveTowardSafe(eu, au);
            }
            if (self.nearestOpponent(1, eu.*)) |ti| {
                if (inAttackRange(eu.*, self.units[0][ti])) {
                    const res = self.resolveClash(1, ei, ti, 0, true);
                    if (res.dmg > 0) enemy_hits += 1;
                }
            }
        }
        // Reset Allied units & apply Fortress heal for the new turn.
        for (&self.units[0]) |*au| {
            if (!au.active) continue;
            au.acted = false;
            au.defending = false;
            if (self.terrainAt(au.x, au.y) == .fortress and au.hp < au.max_hp) au.hp += 1;
        }
        if (!self.checkVictory()) {
            self.turn +|= 1;
            self.phase = .command;
            self.selected_unit = null;
            self.setSummary("Turn {d}: Enemy phase done ({d} clashes). Allies {d} vs {d}.", .{
                self.turn,
                enemy_hits,
                self.activeCount(0),
                self.activeCount(1),
            });
        }
    }

    fn allAlliesActed(self: *const Session) bool {
        for (self.units[0]) |u| if (u.active and !u.acted) return false;
        return true;
    }

    pub fn update(self: *Session, input: SessionInput) void {
        switch (self.phase) {
            .result => return,
            .command => {
                if (input.up) {
                    self.command_index = (self.command_index + 3) % 4;
                    return;
                }
                if (input.down) {
                    self.command_index = (self.command_index + 1) % 4;
                    return;
                }
                if (input.left or input.right) {
                    self.phase = .unit_select;
                    self.setSummary("Tactical Grid: Move cursor to an Allied unit and press Confirm.", .{});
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
                if (cmd == .tactical) {
                    self.phase = .unit_select;
                    self.setSummary("Tactical Grid: Select an Allied unit (Arrows + Confirm, Cancel to return).", .{});
                    return;
                }

                // Army-wide Advance or War Skill Surge.
                const atk_bonus: i32 = if (cmd == .war_skill) 3 else 0;
                var allied_hits: u16 = 0;
                for (&self.units[0], 0..) |*au, ai| {
                    if (!au.active) continue;
                    if (cmd == .war_skill and au.skill_uses > 0) {
                        _ = self.executeWarSkill(ai);
                        allied_hits += 1;
                        continue;
                    }
                    const ei = self.nearestOpponent(0, au.*) orelse break;
                    if (!inAttackRange(au.*, self.units[1][ei])) {
                        self.moveTowardSafe(au, self.units[1][ei]);
                    }
                    if (self.nearestOpponent(0, au.*)) |ti| {
                        const dist = @abs(@as(i32, au.x) - @as(i32, self.units[1][ti].x)) + @abs(@as(i32, au.y) - @as(i32, self.units[1][ti].y));
                        if (dist <= au.unit_class.attackRange() + 1 or cmd == .war_skill) {
                            _ = self.resolveClash(0, ai, ti, atk_bonus, true);
                            allied_hits += 1;
                        }
                    }
                    au.acted = true;
                }
                if (!self.checkVictory()) {
                    self.runEnemyPhase();
                    if (self.phase != .result) {
                        self.setSummary("Turn {d}: {s} ({d} vs {d}, {d} strikes).", .{
                            self.turn,
                            @tagName(cmd),
                            self.activeCount(0),
                            self.activeCount(1),
                            allied_hits,
                        });
                    }
                }
            },
            .unit_select => {
                if (input.cancel) {
                    self.phase = .command;
                    return;
                }
                if (input.left and self.cursor_x > 0) self.cursor_x -= 1;
                if (input.right and self.cursor_x + 1 < grid_w) self.cursor_x += 1;
                if (input.up and self.cursor_y > 0) self.cursor_y -= 1;
                if (input.down and self.cursor_y + 1 < grid_h) self.cursor_y += 1;
                if (input.confirm) {
                    if (self.unitAt(0, self.cursor_x, self.cursor_y)) |idx| {
                        if (!self.units[0][idx].acted) {
                            self.selected_unit = idx;
                            self.origin_x = self.units[0][idx].x;
                            self.origin_y = self.units[0][idx].y;
                            self.phase = .unit_move;
                            self.setSummary("Move {s} ({s}, MV {d}) to a blue tile and Confirm.", .{
                                self.units[0][idx].name(),
                                self.units[0][idx].unit_class.shortTag(),
                                self.units[0][idx].unit_class.moveRange(),
                            });
                        } else {
                            self.setSummary("{s} has already acted this turn.", .{self.units[0][idx].name()});
                        }
                    }
                }
            },
            .unit_move => {
                const idx = self.selected_unit orelse {
                    self.phase = .unit_select;
                    return;
                };
                if (input.cancel) {
                    self.cursor_x = self.origin_x;
                    self.cursor_y = self.origin_y;
                    self.selected_unit = null;
                    self.phase = .unit_select;
                    return;
                }
                if (input.left and self.cursor_x > 0) self.cursor_x -= 1;
                if (input.right and self.cursor_x + 1 < grid_w) self.cursor_x += 1;
                if (input.up and self.cursor_y > 0) self.cursor_y -= 1;
                if (input.down and self.cursor_y + 1 < grid_h) self.cursor_y += 1;
                if (input.confirm) {
                    if (self.canReachTile(idx, self.cursor_x, self.cursor_y)) {
                        self.units[0][idx].x = self.cursor_x;
                        self.units[0][idx].y = self.cursor_y;
                        self.unit_action_index = 0;
                        self.phase = .unit_action;
                        self.setSummary("Choose action for {s} on {s}.", .{
                            self.units[0][idx].name(),
                            self.terrainAt(self.cursor_x, self.cursor_y).label(),
                        });
                    } else {
                        self.setSummary("Tile out of movement range or blocked.", .{});
                    }
                }
            },
            .unit_action => {
                const idx = self.selected_unit orelse {
                    self.phase = .unit_select;
                    return;
                };
                if (input.cancel) {
                    self.units[0][idx].x = self.origin_x;
                    self.units[0][idx].y = self.origin_y;
                    self.cursor_x = self.origin_x;
                    self.cursor_y = self.origin_y;
                    self.phase = .unit_move;
                    return;
                }
                if (input.up) self.unit_action_index = (self.unit_action_index + 3) % 4;
                if (input.down) self.unit_action_index = (self.unit_action_index + 1) % 4;
                if (!input.confirm) return;
                const act: UnitAction = @fromBackingInt(@intCast(self.unit_action_index));
                switch (act) {
                    .attack => {
                        var hit_target: ?usize = null;
                        for (self.units[1], 0..) |eu, ei| {
                            if (eu.active and inAttackRange(self.units[0][idx], eu)) {
                                hit_target = ei;
                                break;
                            }
                        }
                        if (hit_target) |ei| {
                            const res = self.resolveClash(0, idx, ei, 0, true);
                            self.setSummary("{s} engaged {s} ({d} dmg / {d} counter)!", .{
                                self.units[0][idx].name(),
                                self.units[1][ei].name(),
                                res.dmg,
                                res.counter_dmg,
                            });
                            self.units[0][idx].acted = true;
                        } else {
                            self.setSummary("No enemy within range {d} -- holding position.", .{self.units[0][idx].unit_class.attackRange()});
                            self.units[0][idx].acted = true;
                        }
                    },
                    .skill => {
                        if (!self.executeWarSkill(idx)) {
                            self.setSummary("No War Skill charges remaining.", .{});
                            return;
                        }
                    },
                    .wait => {
                        self.units[0][idx].acted = true;
                        self.units[0][idx].defending = true;
                        self.setSummary("{s} holds position (+3 DEF).", .{self.units[0][idx].name()});
                    },
                    .end_turn => {
                        self.units[0][idx].acted = true;
                        self.selected_unit = null;
                        if (!self.checkVictory()) self.runEnemyPhase();
                        return;
                    },
                }
                self.selected_unit = null;
                if (self.checkVictory()) return;
                if (self.allAlliesActed()) {
                    self.runEnemyPhase();
                } else {
                    self.phase = .unit_select;
                }
            },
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

    // Tactical Grid interactive selection -> BFS movement -> War Skill -> enemy phase
    var tac = Session.initFallback(2, 11);
    tac.update(.{ .right = true }); // enters .unit_select
    try std.testing.expectEqual(Session.Phase.unit_select, tac.phase);
    tac.update(.{ .confirm = true }); // selects unit 0 under cursor
    try std.testing.expectEqual(Session.Phase.unit_move, tac.phase);
    try std.testing.expect(tac.selected_unit != null);
    const before_x = tac.units[0][tac.selected_unit.?].x;
    tac.update(.{ .right = true });
    tac.update(.{ .confirm = true }); // moves 1 tile right
    try std.testing.expectEqual(Session.Phase.unit_action, tac.phase);
    try std.testing.expectEqual(before_x + 1, tac.units[0][tac.selected_unit.?].x);
    tac.update(.{ .down = true }); // select War Skill
    tac.update(.{ .confirm = true });
    try std.testing.expectEqual(Session.Phase.unit_select, tac.phase);
}
