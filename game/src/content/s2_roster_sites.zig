//! Source-only US A70/A46 candidate requests. A46 selects a staged
//! address, not a named ROM overlay or accomplished character acquisition.
const std = @import("std");
const zon = @import("zon_load");
const Sha = std.crypto.hash.sha2.Sha256;
pub const schema = "suikoden2-roster-sites/1";
const eq = struct {
    fn bytes(a: []const u8, b: []const u8) bool {
        return std.mem.eql(u8, a, b);
    }
}.bytes;

pub const Site = struct {
    scene: u8,
    event: u16,
    pc: u32,
    script_offset: u32,
    room_id: ?[]const u8 = null,
    instruction_hex: []const u8,
};
pub const Area = struct { id: []const u8, region: u8, area: u8, lba: u32, bytes: u32, sha256: []const u8, sites: []const Site };
pub const Entry = struct { cid: u8, role: u8 };
pub const Request = struct {
    mode: u8,
    bank: enum { first, second },
    count: u8,
    entries: [4]Entry,
    pub fn members(self: *const Request) []const Entry {
        return self.entries[0..self.count];
    }
};

/// SLUS 800A017C..01D4 copies the counted payload into +12CA. This
/// qualified source slice is the observed mode/count, ordered CID/type
/// pairs, and exact adjacent A46 A,B. A46 (800A0B28..0B74) reads the
/// selected staged-address owner; B=0 selects state 0x32, not a commit.
pub fn decode(hex: []const u8) !Request {
    var bytes: [15]u8 = undefined;
    if (hex.len < 18 or hex.len > 30 or hex.len % 2 != 0) return error.BadS2RosterInstruction;
    const ins = std.fmt.hexToBytes(bytes[0 .. hex.len / 2], hex) catch return error.BadS2RosterInstruction;
    const mode = ins[2];
    const count: usize = ins[3];
    if (ins[0] != 0x70 or mode > 1 or count == 0 or count > 4 or
        ins.len != count * 2 + 7 or ins[1] != count * 2 + 2) return error.BadS2RosterInstruction;
    const call = count * 2 + 4;
    if (ins[call] != 0x46 or ins[call + 2] != 0 or (ins[call + 1] != 0 and ins[call + 1] != 2)) return error.BadS2RosterInstruction;
    var result = Request{ .mode = mode, .count = @intCast(count), .bank = if (ins[call + 1] == 0) .first else .second, .entries = @splat(.{ .cid = 0, .role = 0 }) };
    for (result.entries[0..count], 0..) |*entry, i| {
        const cid = ins[4 + 2 * i];
        const role = ins[5 + 2 * i];
        if (cid == 0 or role > 2) return error.BadS2RosterInstruction;
        entry.* = .{ .cid = cid, .role = role };
    }
    return result;
}
pub const Counts = struct {
    overlays: u32 = 0,
    source_requests: u32 = 0,
    event_packet_requests: u32 = 0,
    source_only_requests: u32 = 0,
    first_bank_requests: u32 = 0,
    second_bank_requests: u32 = 0,
    mode0_requests: u32 = 0,
    mode1_requests: u32 = 0,
};
pub fn measure(areas: []const Area) Counts {
    var c: Counts = .{ .overlays = @intCast(areas.len) };
    for (areas) |area| for (area.sites) |s| {
        const r = decode(s.instruction_hex) catch continue; // validate rejects malformed inputs
        c.source_requests += 1;
        if (s.room_id != null) c.event_packet_requests += 1 else c.source_only_requests += 1;
        if (r.bank == .first) c.first_bank_requests += 1 else c.second_bank_requests += 1;
        if (r.mode == 0) c.mode0_requests += 1 else c.mode1_requests += 1;
    };
    return c;
}

const Evidence = struct {
    schema: []const u8,
    scope: []const u8,
    overlays: []const struct {
        id: []const u8,
        region: u8,
        area: u8,
        lba: u32,
        bytes: u32,
        sha256: []const u8,
        registered: bool,
        scenes: []const struct {
            logical: u8,
            event_count: u32,
            room_id: ?[]const u8 = null,
            withheld: []const struct { ordinal: u16, script_offset: u32, script_hex: []const u8 },
        },
    },
};
fn writeInt(hash: *Sha, comptime T: type, val: T) void {
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, val, .little);
    hash.update(&buf);
}
fn matches(script: []const u8, at: u32, hex: []const u8) bool {
    const i = @as(usize, at) * 2;
    return i <= script.len and std.mem.startsWith(u8, script[i..], hex);
}
fn sourceStamp(id: []const u8) ?[]const u8 {
    for (area_sources) |r| if (eq(r[0], id)) return r[1];
    return null;
}
fn verifySource(a: Area) !void {
    const expected = sourceStamp(a.id) orelse {
        if (a.sites.len != 0) return error.S2RosterOriginalMismatch;
        return;
    };
    var sha = Sha.init(.{});
    sha.update(a.id);
    sha.update(&.{ 0, a.region, a.area });
    writeInt(&sha, u32, a.lba);
    writeInt(&sha, u32, a.bytes);
    var area_sha: [32]u8 = undefined;
    if (a.sha256.len != 64) return error.S2RosterOriginalMismatch;
    sha.update(std.fmt.hexToBytes(&area_sha, a.sha256) catch return error.S2RosterOriginalMismatch);
    var prev: ?Site = null;
    for (a.sites) |s| {
        _ = try decode(s.instruction_hex);
        if (prev) |last| {
            if (s.scene < last.scene or (s.scene == last.scene and (s.event < last.event or (s.event == last.event and s.pc <= last.pc))))
                return error.S2RosterOriginalMismatch;
        }
        prev = s;
        sha.update(&.{s.scene});
        writeInt(&sha, u16, s.event);
        writeInt(&sha, u32, s.pc);
        writeInt(&sha, u32, s.script_offset);
        var buf: [15]u8 = undefined;
        const ins = std.fmt.hexToBytes(buf[0 .. s.instruction_hex.len / 2], s.instruction_hex) catch return error.BadS2RosterInstruction;
        writeInt(&sha, u16, @intCast(ins.len));
        sha.update(ins);
    }
    var sum: [32]u8 = undefined;
    sha.final(&sum);
    if (!eq(expected, &std.fmt.bytesToHex(sum, .lower))) return error.S2RosterOriginalMismatch;
}

fn validateScope(areas: []const Area, scope: []const u8) !void {
    if (areas.len == 0 or areas.len > 244) return error.S2RosterFieldMismatch;
    var field_regions: [11]bool = @splat(false);
    var world_slots: [11]bool = @splat(false);
    var n_fields: usize = 0;
    for (areas, 0..) |a, i| {
        for (areas[0..i]) |p| {
            if (eq(a.id, p.id) or (a.region == p.region and a.area == p.area)) return error.S2RosterFieldMismatch;
        }
        if (a.region == 12) {
            if (a.area >= world_slots.len or a.id.len != 2 or a.id[0] != 'W' or a.id[1] != 'A' + a.area)
                return error.S2RosterFieldMismatch;
            world_slots[a.area] = true;
        } else {
            if (a.region >= field_regions.len or a.id.len != 4 or a.id[0] != 'V' or a.id[1] != 'A' + a.region or
                a.id[2] < '0' or a.id[2] > '9' or a.id[3] < '0' or a.id[3] > '9') return error.S2RosterFieldMismatch;
            const physical = (a.id[2] - '0') * 10 + (a.id[3] - '0');
            if (physical == 0 or a.area != physical - 1) return error.S2RosterFieldMismatch;
            field_regions[a.region] = true;
            n_fields += 1;
        }
    }
    for (field_regions, world_slots) |field, world| if (field != world) return error.S2RosterFieldMismatch;
    if (std.ascii.eqlIgnoreCase(scope, "all")) {
        if (areas.len != 244 or n_fields != 233) return error.S2RosterFieldMismatch;
        for (world_slots) |present| if (!present) return error.S2RosterFieldMismatch;
        for (area_sources) |row| {
            for (areas) |a| {
                if (eq(a.id, row[0])) break;
            } else return error.S2RosterFieldMismatch;
        }
    } else if (std.ascii.eqlIgnoreCase(scope, "chapter1")) {
        if (n_fields != 26 or areas.len != 27 or !field_regions[0]) return error.S2RosterFieldMismatch;
    } else {
        const requested = if (std.ascii.eqlIgnoreCase(scope, "opening")) "VA01,VA05,VA09" else scope;
        var it = std.mem.splitScalar(u8, requested, ',');
        var matched: [244]bool = @splat(false);
        var count: usize = 0;
        while (it.next()) |raw| {
            const id = std.mem.trim(u8, raw, " \t\r\n");
            if (id.len == 0) continue;
            for (areas, 0..) |a, i| {
                if (a.region != 12 and std.ascii.eqlIgnoreCase(id, a.id)) {
                    if (!matched[i]) count += 1;
                    matched[i] = true;
                    break;
                }
            } else return error.S2RosterFieldMismatch;
        }
        if (count != n_fields) return error.S2RosterFieldMismatch;
    }
}

/// Both producer and reader check the independently measured original pairs
/// before serializing or binding any evidence. Invalid requested scopes must
/// not produce a package that its own loader would refuse.
pub fn validateOriginals(areas: []const Area, scope: []const u8) !void {
    try validateScope(areas, scope);
    for (areas) |area| try verifySource(area);
}

/// Bind already-verified evidence to the emitted/withheld original owners.
/// Neither a source PC nor this packet binding proves recruitment.
pub fn bind(areas: []const Area, events: anytype, scene_bytes: []const u8, allocator: std.mem.Allocator, scope: []const u8) !void {
    if (scene_bytes.len > 8 * 1024 * 1024) return error.S2RosterFieldMismatch;
    const ledger = try zon.parseWire(Evidence, allocator, scene_bytes, .{ .ignore_unknown_fields = true });
    defer ledger.deinit();
    if (!eq(ledger.value.schema, "suikoden2-scene-sources/1") or !eq(ledger.value.scope, scope) or ledger.value.overlays.len != areas.len)
        return error.S2RosterFieldMismatch;
    for (areas, ledger.value.overlays) |a, src| {
        if (!eq(a.id, src.id) or a.region != src.region or a.area != src.area or a.lba != src.lba or a.bytes != src.bytes or !eq(a.sha256, src.sha256))
            return error.S2RosterFieldMismatch;
        for (a.sites) |s| {
            const scene = for (src.scenes) |sc| {
                if (sc.logical == s.scene) break sc;
            } else return error.S2RosterFieldMismatch;
            if (s.event >= scene.event_count or (s.room_id != null) != (scene.room_id != null)) return error.S2RosterFieldMismatch;
            if (s.room_id) |id| {
                if (!src.registered or !eq(id, scene.room_id.?)) return error.S2RosterFieldMismatch;
                const room = events.findRoom(id) orelse return error.S2RosterFieldMismatch;
                if (!eq(room.area_id, a.id) or room.region != a.region or room.area != a.area or room.scene_index != s.scene or
                    s.event >= room.events.len or !matches(room.events[s.event].script_hex, s.pc, s.instruction_hex)) return error.S2RosterFieldMismatch;
            } else {
                if (s.event >= scene.withheld.len) return error.S2RosterFieldMismatch;
                const e = scene.withheld[s.event];
                if (e.ordinal != s.event or e.script_offset != s.script_offset or !matches(e.script_hex, s.pc, s.instruction_hex))
                    return error.S2RosterFieldMismatch;
            }
        }
    }
}
const area_sources = [_][2][]const u8{
    .{ "VA01", "9b61e833c32674719e7749748ea7bb3e7f3a3aa7adc4b8fdeeea627bd2772dd7" },
    .{ "VB02", "fe88b01164294869e4f0a40ff2da40aa8b778980446124a8f992431dc751d851" },
    .{ "VB03", "9adad67ea4562bcf5da394dc836351e5125f125f8aca8d882ef8767d9a722202" },
    .{ "VB05", "569a597ab78dd648e51edb53927aa5f708436340599ef8e62643a258e5a34860" },
    .{ "VB06", "1e26d5c1f190d726a2765f933f68cb4bb468f8bfec001cacaacf8f398360f366" },
    .{ "VB07", "132b19b6ec7e50596e14961f4d07b711324aa2d582860bcf9ced776c1a3232bb" },
    .{ "VB11", "43ea9da8bcf8b5176a51e190820d22906c1b7490c746a1dfc2b79b024569eb64" },
    .{ "VC01", "36a0d97451cae2ab25a2028a332beffda8b2f3fbed5e0cf69c9b39207934cd1d" },
    .{ "VC02", "7b709031b1b59eb41818f69876658c6b4895016ac7f9aa5f4da07d741df0018b" },
    .{ "VC11", "07c54a9c732989e462ea6e88464b1b9b50ae98e62bb5e5819869d6c200f947ce" },
    .{ "VC21", "5826192b15dc996b3b5713f0b259221e680f819f7ed328e72410ea283b150870" },
    .{ "VC25", "5471a902031cc1a690ca9e7f6474f1950fa46282e721970c9e2bd9601169b324" },
    .{ "VD01", "85e2c2b38fbf39e27b6d940873a2a8d6770b62bcc91decbe3301cfe3f97cccba" },
    .{ "VD02", "0b71b8068bd0991bf7942cd13ba2a5f18f02d616b27edda9ff94503f17c6d9a5" },
    .{ "VD03", "bbcd054cbadd1b8e13fca4ac0753cdda41dd001db828a469e96fe630b37e4ee4" },
    .{ "VD05", "76e8fdb1a90882491e777546526f25e92163138de50d2e775d62ee89c88d1420" },
    .{ "VD06", "f51e476699e5d821f068372450f6e022d78474de40652087ce553e08a4545014" },
    .{ "VD07", "c700d1351827c87b0773b8e75291242831b207c7111d11348366432f9bf870a6" },
    .{ "VD16", "56367c6368137d4a22cfcc28f6d2dddb4dbad37d35c50040a439c5841febc267" },
    .{ "VD17", "e9fe4bc54092afd5e1578630c010268ad3b510e7e6b7fdca60e1ce03d91fa1d4" },
    .{ "VE02", "2898992136b354a82461997c546d1c3a896a3911e1b47c9e7bb1a27479fc1e7e" },
    .{ "VE03", "e7311a09755fae560604cbaea4c48688ee051e008eefc7086858cc0069a7c844" },
    .{ "VE04", "a76926e930c32c5212e8d1c7165407c53e0057db71bc7105d5cea354ceedce56" },
    .{ "VE07", "ccf3ac0f16ca59bb024f81f2ffb16f95c930d85ec15559f9c5433ef6a0b63591" },
    .{ "VE13", "a17f0c05266eb2e1281be410f701926e2846df496ea1f802a724f5e542579b1d" },
    .{ "VE17", "f4a3b1de2a8b64dd973d326494fbab8820ffe9f71fb43a700f7a6089a306a23a" },
    .{ "VF02", "bb327d577d3caf95d613836d942503a1faeb147099f6fc617493cbe7e09b061a" },
    .{ "VF03", "b63c1fcdedf335a61873c3431d7c54fd8591d084b7a8f600a9b82be9fda8c08f" },
    .{ "VF05", "841e96cf7a665c6c02dcf6408a31a34d7fa4a6aaf4231472065e26206e10f5f4" },
    .{ "VF07", "57ffc060a937f429bfa3069a6ae37bbbf35c188f31f2c12f16bc2a62215972b8" },
    .{ "VG03", "929c6678692b47be945b14967c46209fead4041fdfb4d2492ff4d031a887ea6c" },
    .{ "VG06", "d624c36fe7abc7b2e5ace534cd69f672650b3562b46f82e37b5846af65e52606" },
    .{ "VG07", "2e932cbadd8d9938848e738593bf9ec53d6cee23f9698badbf370bf8691ec519" },
    .{ "VG13", "b8d81e249af052dfdc8edfdaae005f27300c25b2a2b94d9475f8f68e8eea3c8f" },
    .{ "VG16", "ac79606d6f2811e5b7265f1ea448e6972c02d529edf85234b83040d9aacfc708" },
    .{ "VG18", "640a97d7bc0dde9cebb619afaa8b6016365cb78afc5edb98b83b3b503838ec24" },
    .{ "VH01", "db2d3c06c541038d88f606a26350a549bbce433420c944b1bbe3976e63bf865b" },
    .{ "VH03", "f2439d620f63d45e481768d0d27ab8df82bd66a9c6dc4d89aec322c16eb7702c" },
    .{ "VH06", "d5063208651538510a24fa5739405a937d42e5d3c079c80d8b61e4b71e83e995" },
    .{ "VH11", "c70007f033df335f2ecc711a16c04602e94fe22df8cfd464c69f8f10209e4522" },
    .{ "VH15", "7e3c1bf8184844de834d7fc0fcfc01da3f3e73ca8ca1ae98c0b24dd24d394ec8" },
    .{ "VH16", "107673dc36af663af803ff2c848e113939b9f2bbdc2209fa9f0220a1be2c1460" },
    .{ "VH17", "a8a720451e08b5593b9f9f7cef20caf18eaeaaa01b18a68c33d03e8b987b5798" },
    .{ "VI01", "2d9c6e24b38d454525b7ab72c475a68e94aed1c1c1724c34f5f8cb1a6047eb1f" },
    .{ "VI12", "85a0375e40db100ad889bbb9c0c962a90cc6bb4a0e12e1bed9ba05a7d42b3493" },
    .{ "VI13", "c9bc3e505ed3a80353c109471f27e933b117fec5f7e96b617d9b58ef9d15c4d4" },
    .{ "VK07", "a6fb2895a0108b6b157c30482e4b52da1c7d6b15ab6d832d2f1a22934ce9cdf9" },
    .{ "VK10", "fcd78e64cbea31d817e93eeb756779e7367070e908d9fbcbe44c194191a7b6f8" },
    .{ "VK13", "5f97e054e94878a706b575bdc9a312d065db086b196fa8b55ad2a8ba172f2531" },
    .{ "VK16", "40c30de554dc912221edd67075fc8520cf7ab062e00f9a4d5d589dd77cdfcc34" },
    .{ "VK24", "59405a9e1868a898493126d9bdf045f784fabc60b03bc8360a77e9aa7b15c0cb" },
    .{ "VK27", "d1d504890da1ee43385a1ac7f770ff282a7f16166a9b1b9e3b6b1b808f7cc34c" },
    .{ "VK29", "008af671d2f9651320c27359a11914d8aa5533a18697bb376132cbf97509c0ba" },
};

test "native stage/request preserves ordered raw identities without asserting a commit" {
    const r = try decode("700401015001460200");
    try std.testing.expect(r.mode == 1 and r.bank == .second and r.members().len == 1);
    try std.testing.expectEqual(Entry{ .cid = 80, .role = 1 }, r.members()[0]);
    try std.testing.expectError(error.BadS2RosterInstruction, decode("700401015001460201"));
    try std.testing.expectError(error.BadS2RosterInstruction, decode("7004010150014602"));
    try std.testing.expectError(error.BadS2RosterInstruction, decode("700601014601460200"));
}

test "scope requires the actual physical area and its matching world owner" {
    const a = Area{ .id = "VA01", .region = 0, .area = 0, .lba = 0, .bytes = 1, .sha256 = "", .sites = &.{} };
    const w = Area{ .id = "WA", .region = 12, .area = 0, .lba = 0, .bytes = 1, .sha256 = "", .sites = &.{} };
    try validateScope(&.{ a, w }, " va01 ");
    try std.testing.expectError(error.S2RosterFieldMismatch, validateScope(&.{ a, w }, "VA01,VA03"));
    try std.testing.expectError(error.S2RosterFieldMismatch, validateScope(&.{ a, w, a }, "VA01"));
    try std.testing.expectError(error.S2RosterFieldMismatch, validateScope(&.{a}, "VA01"));
    try std.testing.expectError(error.S2RosterFieldMismatch, validateScope(&.{ a, w }, "all"));
}
