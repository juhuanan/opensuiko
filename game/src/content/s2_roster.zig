//! Read-only, native S2 source identities. A name row, a PLAY registration,
//! a Tablet position, a detective hint and a request to a staged module are
//! different things. None of them establishes that a character has joined.
const std = @import("std");
const zon = @import("zon_load");
pub const sites = @import("s2_roster_sites");
const Sha = std.crypto.hash.sha2.Sha256;
pub const schema = "suikoden2-roster-sources/1";
pub const max_bytes = 512 * 1024;
pub const ledger_max = 8 * 1024 * 1024;
pub const retail_exe = "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1";

pub const DisplayRule = enum { fixed, selector_588, selector_589, alternate_if_other, alternate_if_both };
/// Original STONE +2520..2644 display substitutions, not unlock predicates.
/// 49/50 use two different saved selectors; 12/73 can display 17 when the
/// other is registered. 117 can instead display 122 under two state tests.
pub fn displayRule(default_cid: u8) DisplayRule {
    return switch (default_cid) {
        49 => .selector_588,
        50 => .selector_589,
        12, 73 => .alternate_if_other,
        117 => .alternate_if_both,
        else => .fixed,
    };
}
pub const Star = struct { slot: u8, cid: u8, label: []const u8, display_rule: DisplayRule };
/// The shared no-hint pointer is distinct from an out-of-range target.
/// Unknown original text glyphs retain the existing text decoder's escapes.
pub const Hint = struct { cid: u8, text_offset: u32, text: ?[]const u8 = null };
pub const Identities = struct { names: []const []const u8, stars: []const Star, hints: []const Hint };
pub const Role = enum(u8) { active, guest };
pub const Bank = struct { role: Role, cid: u8, path: []const u8, lba: u32, bytes: u32 };
pub const Source = struct { path: []const u8, lba: u32, bytes: u32, sha256: []const u8 };

fn eq(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}
pub fn sha(bytes: []const u8) [64]u8 {
    var d: [32]u8 = undefined;
    Sha.hash(bytes, &d, .{});
    return std.fmt.bytesToHex(d, .lower);
}
fn word(h: *Sha, n: u32) void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, n, .little);
    h.update(&buf);
}
fn field(h: *Sha, s: []const u8, max: usize) !void {
    if (s.len > max or !std.unicode.utf8ValidateSlice(s)) return error.InvalidS2RosterText;
    word(h, @intCast(s.len));
    h.update(s);
}
fn digest(hex: []const u8) ![32]u8 {
    if (hex.len != 64) return error.InvalidS2RosterHash;
    var d: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&d, hex) catch return error.InvalidS2RosterHash;
    if (!eq(hex, &std.fmt.bytesToHex(d, .lower))) return error.InvalidS2RosterHash;
    return d;
}
pub fn claim(hex: []const u8) ![64]u8 {
    return std.fmt.bytesToHex(try digest(hex), .lower);
}
fn stamp(h: *Sha, expected: []const u8) bool {
    return eq(&std.fmt.bytesToHex(h.finalResult(), .lower), expected);
}
fn checkSources(files: [3]Source) !void {
    var h = Sha.init(.{});
    for (files) |f| {
        try field(&h, f.path, 128);
        word(&h, f.lba);
        word(&h, f.bytes);
        h.update(&try digest(f.sha256));
    }
    if (!stamp(&h, "5005102a49253f7765d4ab6f13e322fae3f2796285b7609621de22651711c79a")) return error.S2RosterTableSourceMismatch;
}
pub fn checkIdentities(ids: Identities) !void {
    if (ids.names.len != 180 or ids.stars.len != 108 or ids.hints.len != 122) return error.InvalidS2RosterDimensions;
    var h = Sha.init(.{});
    for (ids.names) |name| try field(&h, name, 64); // empty and duplicate dictionary labels have distinct physical indexes
    var seen = std.StaticBitSet(256).empty;
    for (ids.stars, 1..) |s, index| {
        if (index != s.slot or s.cid == 0 or s.cid >= ids.names.len or ids.names[s.cid].len == 0 or seen.isSet(s.cid) or s.display_rule != displayRule(s.cid)) return error.InvalidS2TabletRow;
        seen.set(s.cid);
        h.update(&.{ s.slot, s.cid });
        try field(&h, s.label, 48);
        try field(&h, @tagName(s.display_rule), 32);
    }
    for (ids.hints, 1..) |r, cid| {
        if (r.cid != cid or r.text_offset < 0x10bb4 or r.text_offset >= 0x1280c or (r.text_offset == 0x10bb4) != (r.text == null)) return error.InvalidS2DetectiveHint;
        h.update(&.{r.cid});
        word(&h, r.text_offset);
        try field(&h, r.text orelse "", 4096);
    }
    // Independent NAME/STONE/TANTEI decoder; source bytes are never shipped.
    if (!stamp(&h, "fe3be5cdb4bb9681cf57b317228cc774c4ce8d78f798119e3005f7e2792e02f3")) return error.S2RosterIdentityMismatch;
}
pub fn checkBanks(banks: []const Bank, names: []const []const u8) !void {
    if (banks.len != 111) return error.InvalidS2PartyRegistration;
    var h = Sha.init(.{});
    var seen: [2]std.StaticBitSet(256) = @splat(.empty);
    for (banks, 0..) |b, i| {
        const r = @backingInt(b.role);
        if (b.cid == 0 or b.cid >= names.len or names[b.cid].len == 0 or seen[r].isSet(b.cid) or (i < 83) != (b.role == .active) or
            !std.mem.startsWith(u8, b.path, "CDROM/120_PLAY/") or b.lba == 0 or b.bytes < 36) return error.InvalidS2PartyRegistration;
        seen[r].set(b.cid);
        h.update(&.{ r, b.cid });
        try field(&h, b.path, 128);
        word(&h, b.lba);
        word(&h, b.bytes);
    }
    // An independent pass matched BOTH native SLUS tables to the keyed ISO
    // extents and PLAY header CIDs. 17 CIDs occur in two different roles.
    if (!stamp(&h, "021d42de7ed64a80b19c0631c70dc9cd90da398add5940d6ceef5d279c0aba89")) return error.S2RosterPlayMismatch;
}
pub const Packet = struct {
    schema: []const u8,
    scope: []const u8,
    executable_sha256: []const u8,
    event_packet_sha256: []const u8,
    scene_sources_sha256: []const u8,
    source_files: [3]Source,
    identities: Identities,
    play: []const Bank,
    areas: []const sites.Area,
    coverage: sites.Counts,
    semantics: enum { source_only },
    recruitment_conditions: enum { unbound },

    /// Dictionary rows, not fame/status, not mutable save-name strings.
    pub fn nameRow(p: *const Packet, cid: u8) ?[]const u8 {
        return if (cid < p.identities.names.len) p.identities.names[cid] else null;
    }
    pub fn star(p: *const Packet, slot: u8) ?*const Star {
        return if (slot > 0 and slot <= p.identities.stars.len) &p.identities.stars[slot - 1] else null;
    }
    pub fn hint(p: *const Packet, cid: u8) ?*const Hint {
        return if (cid > 0 and cid <= p.identities.hints.len) &p.identities.hints[cid - 1] else null;
    }
    pub fn bank(p: *const Packet, role: Role, cid: u8) ?*const Bank {
        for (p.play) |*b| if (b.role == role and b.cid == cid) return b;
        return null;
    }
    pub fn area(p: *const Packet, id: []const u8) ?*const sites.Area {
        for (p.areas) |*r| if (eq(r.id, id)) return r;
        return null;
    }
    pub fn verify(p: *const Packet) !void {
        if (!eq(p.schema, schema) or !eq(p.executable_sha256, retail_exe) or p.scope.len == 0 or p.scope.len > 2048 or p.areas.len == 0 or p.areas.len > 244) return error.InvalidS2Roster;
        _ = try claim(p.event_packet_sha256);
        _ = try claim(p.scene_sources_sha256);
        try checkSources(p.source_files);
        try checkIdentities(p.identities);
        try checkBanks(p.play, p.identities.names);
        try sites.validateOriginals(p.areas, p.scope);
        for (p.areas) |ar| for (ar.sites) |s| {
            const req = try sites.decode(s.instruction_hex);
            for (req.members()) |e| {
                const n = p.nameRow(e.cid) orelse return error.InvalidS2RequestCharacter;
                if (n.len == 0) return error.InvalidS2RequestCharacter;
            }
        };
        if (!std.meta.eql(p.coverage, sites.measure(p.areas))) return error.InvalidS2RequestCoverage;
        if (std.ascii.eqlIgnoreCase(p.scope, "all") and (p.coverage.overlays != 244 or p.coverage.source_requests != 157 or p.coverage.event_packet_requests != 154 or p.coverage.source_only_requests != 3)) return error.InvalidS2RequestCoverage;
    }
    pub fn verifyRegional(p: *const Packet) !void {
        if (!eq(p.schema, schema) or p.scope.len == 0 or p.scope.len > 2048 or p.areas.len == 0 or p.areas.len > 244) return error.InvalidS2Roster;
        _ = try claim(p.executable_sha256);
        _ = try claim(p.event_packet_sha256);
        _ = try claim(p.scene_sources_sha256);
        if (p.identities.names.len != 180) return error.InvalidS2RosterDimensions;
        if (p.play.len != 111) return error.InvalidS2PartyRegistration;
        var seen: [2]std.StaticBitSet(256) = @splat(.empty);
        for (p.play, 0..) |b, i| {
            const r = @backingInt(b.role);
            if (b.cid == 0 or b.cid >= p.identities.names.len or p.identities.names[b.cid].len == 0 or seen[r].isSet(b.cid) or (i < 83) != (b.role == .active) or
                !std.mem.startsWith(u8, b.path, "CDROM/120_PLAY/") or b.lba == 0 or b.bytes < 36) return error.InvalidS2PartyRegistration;
            seen[r].set(b.cid);
        }
        for (p.areas) |ar| for (ar.sites) |s| {
            const req = try sites.decode(s.instruction_hex);
            for (req.members()) |e| {
                const n = p.nameRow(e.cid) orelse return error.InvalidS2RequestCharacter;
                if (n.len == 0) return error.InvalidS2RequestCharacter;
            }
        };
        if (!std.meta.eql(p.coverage, sites.measure(p.areas))) return error.InvalidS2RequestCoverage;
    }
    pub fn encode(p: *const Packet, a: std.mem.Allocator) ![]u8 {
        try p.verify();
        return zon.stringifyAllocOptions(a, p.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
    pub fn encodeRegional(p: *const Packet, a: std.mem.Allocator) ![]u8 {
        try p.verifyRegional();
        return zon.stringifyAllocOptions(a, p.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
};
pub fn load(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, events_digest: []const u8, scene_bytes: []const u8, events: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, expected, exe, events_digest, scene_bytes, events, false, false);
}
pub fn loadRegional(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, events_digest: []const u8, scene_bytes: []const u8, events: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, expected, exe, events_digest, scene_bytes, events, true, false);
}
pub fn loadModified(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, scene_bytes: []const u8, events: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, "", "", "", scene_bytes, events, true, true);
}
fn loadInner(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, events_digest: []const u8, scene_bytes: []const u8, events: anytype, regional: bool, allow_modified: bool) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes or scene_bytes.len > ledger_max) return error.S2RosterInputTooLarge;
    if (!allow_modified and !eq(&sha(bytes), expected)) return error.S2RosterPackageMismatch;
    const p = try zon.parseWire(Packet, a, bytes, .{});
    errdefer p.deinit();
    if (regional) try p.value.verifyRegional() else try p.value.verify();
    if (!allow_modified) {
        if (!eq(p.value.executable_sha256, exe)) return error.S2RosterDiscMismatch;
        if (!eq(p.value.event_packet_sha256, events_digest) or !eq(p.value.scene_sources_sha256, &sha(scene_bytes))) return error.S2RosterFieldMismatch;
        try sites.bind(p.value.areas, events, scene_bytes, scratch, p.value.scope);
    }
    return p;
}
