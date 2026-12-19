//! Native US A60 service calls. A resource key identifies what a particular
//! original event could request, not an open facility, transaction, current
//! stock or active innkeeper. No entry point here changes gameplay state.
const std = @import("std");
const zon = @import("zon_load");
const items = @import("s2_item_catalogue");
const Sha = std.crypto.hash.sha2.Sha256;
pub const schema = "suikoden2-merchants/1";
pub const max_bytes = 2 * 1024 * 1024;
pub const scene_max = 8 * 1024 * 1024;

pub const Program = struct { selector: u8, file: []const u8, lba: u32, size: u32, entry_offset: u32, sha256: []const u8 };
pub const Key = struct { category: u8, index: u8 };
pub const Shelf = struct {
    primary_offset: ?u32 = null,
    primary: []const Key,
    /// Source count only: availability of secondary/rare items is not bound.
    secondary_count_byte: u8,
};
pub const Resource = struct {
    program: u8, // original physical selector, not index into programs[]
    index: u8,
    table_offset: u32,
    row_offset: u32,
    shelf: ?Shelf = null,
    /// Original signed nonnegative rate per occupied active slot (0..5).
    /// Zero is an actual free rate. Null is not a free stay.
    potch_per_member: ?u16 = null,
};
pub const Hold = enum(u8) { no_area_registration, unsupported_module, unbound_row };
pub const Site = struct {
    scene: u8,
    event: u16,
    pc: u32, // instruction PC in its original event's action stream
    script_offset: u32, // original overlay offset of that stream's start
    room_id: ?[]const u8 = null, // null = deliberately not in the field packet
    instruction_hex: []const u8,
    resource: ?u16 = null, // index into this physical area's own table below
    hold: ?Hold = null,
};
pub const Area = struct {
    id: []const u8,
    region: u8,
    area: u8,
    lba: u32,
    bytes: u32,
    sha256: []const u8,
    loader_flag: ?u8 = null,
    resources: []const Resource,
    sites: []const Site,
    pub fn find(self: *const Area, scene: u8, event: u16, pc: u32) ?*const Site {
        for (self.sites) |*s| if (s.scene == scene and s.event == event and s.pc == pc) return s;
        return null;
    }
    pub fn record(self: *const Area, s: *const Site) ?*const Resource {
        const i = s.resource orelse return null;
        if (self.find(s.scene, s.event, s.pc) != s or i >= self.resources.len) return null;
        return &self.resources[i];
    }
};
pub const Counts = struct {
    overlays: u32 = 0,
    source_calls: u32 = 0,
    event_packet_calls: u32 = 0,
    source_only_calls: u32 = 0,
    bound_calls: u32 = 0,
    unregistered_calls: u32 = 0,
    unsupported_calls: u32 = 0,
    unbound_rows: u32 = 0,
    physical_resources: u32 = 0,
    primary_shelves: u32 = 0,
    inn_rates: u32 = 0,
};
pub fn measure(areas: []const Area) Counts {
    var c: Counts = .{};
    for (areas) |a| {
        c.overlays += 1;
        c.physical_resources += @intCast(a.resources.len);
        for (a.resources) |r| {
            c.primary_shelves += @intFromBool(r.shelf != null);
            c.inn_rates += @intFromBool(r.potch_per_member != null);
        }
        for (a.sites) |s| {
            c.source_calls += 1;
            if (s.room_id != null) c.event_packet_calls += 1 else c.source_only_calls += 1;
            if (s.hold) |h| switch (h) {
                .no_area_registration => c.unregistered_calls += 1,
                .unsupported_module => c.unsupported_calls += 1,
                .unbound_row => c.unbound_rows += 1,
            } else c.bound_calls += 1;
        }
    }
    return c;
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn sha(bytes: []const u8) [64]u8 {
    var raw: [32]u8 = undefined;
    Sha.hash(bytes, &raw, .{});
    return std.fmt.bytesToHex(raw, .lower);
}
fn digest(h: *Sha, raw: []const u8) !void {
    var b: [32]u8 = undefined;
    if (raw.len != 64) return error.InvalidS2MerchantHash;
    _ = std.fmt.hexToBytes(&b, raw) catch return error.InvalidS2MerchantHash;
    if (!eq(&std.fmt.bytesToHex(b, .lower), raw)) return error.InvalidS2MerchantHash;
    h.update(&b);
}
fn num(h: *Sha, comptime T: type, value: T) void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, value, .little);
    h.update(&b);
}
fn resourceHash(h: *Sha, r: Resource) void {
    h.update(&.{ r.program, r.index });
    num(h, u32, r.table_offset);
    num(h, u32, r.row_offset);
    h.update(&.{@intFromBool(r.shelf != null)});
    if (r.shelf) |s| {
        num(h, u32, s.primary_offset orelse 0xffffffff);
        h.update(&.{ s.secondary_count_byte, @intCast(s.primary.len) });
        for (s.primary) |k| h.update(&.{ k.category, k.index });
    }
    num(h, u16, r.potch_per_member orelse 0xffff);
}
fn areaDigest(a: Area) ![64]u8 {
    var h = Sha.init(.{});
    h.update(a.id);
    h.update(&.{ 0, a.region, a.area });
    num(&h, u32, a.lba);
    num(&h, u32, a.bytes);
    try digest(&h, a.sha256);
    num(&h, u16, if (a.loader_flag) |f| f else 0xffff);
    var last: ?u64 = null;
    var used = std.StaticBitSet(256).empty;
    for (a.sites) |s| {
        const order = @as(u64, s.scene) << 48 | @as(u64, s.event) << 32 | s.pc;
        if (last != null and last.? >= order) return error.InvalidS2ServiceSite;
        last = order;
        const hex = s.instruction_hex;
        if (hex.len < 16 or hex.len > 526 or hex.len % 2 != 0) return error.InvalidS2ServiceSite;
        var buf: [263]u8 = undefined;
        const raw = std.fmt.hexToBytes(buf[0 .. hex.len / 2], hex) catch return error.InvalidS2ServiceSite;
        if (raw[0] != 0x60 or @as(usize, raw[7]) + 8 != raw.len or @as(u64, s.script_offset) + s.pc + raw.len > a.bytes) return error.InvalidS2ServiceSite;
        h.update(&.{s.scene});
        num(&h, u16, s.event);
        num(&h, u32, s.pc);
        num(&h, u32, s.script_offset);
        num(&h, u16, @intCast(raw.len));
        h.update(raw);
        if (s.hold) |reason| {
            if (s.resource != null) return error.InvalidS2ServiceSite;
            h.update(&.{@backingInt(reason)});
        } else {
            const id = s.resource orelse return error.InvalidS2ServiceSite;
            if (id >= a.resources.len or a.loader_flag == null) return error.InvalidS2ServiceResource;
            used.set(id);
            const r = a.resources[id];
            const adj: u16 = @intFromBool(a.loader_flag.? == 0);
            if (@as(u16, raw[1]) + adj != r.program) return error.InvalidS2ServiceResource;
            h.update(&.{3});
            resourceHash(&h, r);
        }
    }
    if (used.count() != a.resources.len) return error.InvalidS2ServiceResource;
    return std.fmt.bytesToHex(h.finalResult(), .lower);
}
pub const Packet = struct {
    schema: []const u8,
    scope: []const u8,
    executable_sha256: []const u8,
    item_catalogue_sha256: []const u8,
    event_packet_sha256: []const u8,
    scene_sources_sha256: []const u8,
    programs: [12]Program,
    areas: []const Area,
    coverage: Counts,

    pub fn findArea(self: *const Packet, id: []const u8) ?*const Area {
        for (self.areas) |*a| if (eq(a.id, id)) return a;
        return null;
    }
    pub fn findProgram(self: *const Packet, selector: u8) ?*const Program {
        for (&self.programs) |*p| if (p.selector == selector) return p;
        return null;
    }
    pub fn verify(self: *const Packet) !void {
        return self.verifyInner(items.retail_stamp, false, false);
    }
    pub fn verifyRegional(self: *const Packet, item_stamp: []const u8) !void {
        return self.verifyInner(item_stamp, true, false);
    }
    fn verifyInner(self: *const Packet, expected_item_stamp: []const u8, regional: bool, allow_modified: bool) !void {
        if (!eq(self.schema, schema) or (!allow_modified and !eq(self.item_catalogue_sha256, expected_item_stamp)) or self.scope.len == 0 or self.scope.len > 2048 or self.areas.len == 0 or self.areas.len > 256) return error.InvalidS2Merchants;
        var h = Sha.init(.{});
        for (self.programs) |p| {
            if (p.file.len > 128 or p.size == 0 or p.entry_offset >= p.size) return error.InvalidS2ServiceProgram;
            h.update(&.{p.selector});
            h.update(p.file);
            h.update(&.{0});
            num(&h, u32, p.lba);
            num(&h, u32, p.size);
            num(&h, u32, p.entry_offset);
            try digest(&h, p.sha256);
        }
        if (!regional and !eq(&std.fmt.bytesToHex(h.finalResult(), .lower), program_stamp)) return error.InvalidS2ServiceProgram;
        for (self.areas, 0..) |a, i| {
            if (a.id.len == 0 or a.id.len > 16 or a.bytes == 0 or a.resources.len > 256 or a.sites.len > 1024) return error.InvalidS2ServiceArea;
            for (self.areas[0..i]) |prior| if (eq(prior.id, a.id)) return error.InvalidS2ServiceArea;
            for (a.resources, 0..) |r, j| {
                if (self.findProgram(r.program) == null or @as(u64, r.row_offset) + 4 > a.bytes or @as(u64, r.table_offset) + 4 * @as(u64, r.index) + 4 > a.bytes) return error.InvalidS2ServiceResource;
                if (r.shelf) |s| {
                    if (s.primary.len > 255 or (s.primary.len != 0) != (s.primary_offset != null) or (s.primary_offset != null and @as(u64, s.primary_offset.?) + 2 * s.primary.len > a.bytes)) return error.InvalidS2ServiceResource;
                }
                for (a.resources[0..j]) |n| if (r.program == n.program and r.index == n.index and r.table_offset == n.table_offset) return error.InvalidS2ServiceResource;
            }
            if (!regional) {
                const stamp = try areaDigest(a);
                if (sourceStamp(a.id)) |expected| {
                    if (!eq(&stamp, expected)) return error.S2MerchantSourceMismatch;
                } else if (a.sites.len != 0) return error.S2MerchantSourceMismatch;
            }
        }
        if (!std.meta.eql(measure(self.areas), self.coverage)) return error.InvalidS2MerchantCoverage;
        if (!regional and eq(self.scope, "all") and (self.areas.len != 244 or self.coverage.source_calls != 382 or self.coverage.bound_calls != 297)) return error.InvalidS2MerchantCoverage;
    }

    pub fn encode(self: *const Packet, a: std.mem.Allocator) ![]u8 {
        try self.verify();
        return zon.stringifyAllocOptions(a, self.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
    pub fn encodeRegional(self: *const Packet, a: std.mem.Allocator, item_stamp: []const u8) ![]u8 {
        try self.verifyRegional(item_stamp);
        return zon.stringifyAllocOptions(a, self.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
};

/// Re-read the compiler's existing source→logical scene ledger. In particular,
/// never attach a withheld event to another event that happens to use its bytes.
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
        scenes: []const struct { logical: u8, event_count: u32, room_id: ?[]const u8 = null, withheld: []const struct { ordinal: u16, script_offset: u32, script_hex: []const u8 } },
    },
};
fn matches(script: []const u8, s: Site) bool {
    const from = @as(usize, s.pc) * 2;
    return from <= script.len and std.mem.startsWith(u8, script[from..], s.instruction_hex);
}
pub fn load(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, evidence: []const u8, events: anytype, catalogue: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, expected, exe, event_hash, evidence, events, catalogue, false, false);
}
pub fn loadRegional(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, evidence: []const u8, events: anytype, catalogue: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, expected, exe, event_hash, evidence, events, catalogue, true, false);
}
pub fn loadModified(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, evidence: []const u8, events: anytype, catalogue: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, scratch, bytes, "", "", "", evidence, events, catalogue, true, true);
}
fn loadInner(a: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, evidence: []const u8, events: anytype, catalogue: *const items.Packet, regional: bool, allow_modified: bool) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes or evidence.len > scene_max) return error.S2MerchantInputTooLarge;
    if (!allow_modified and !eq(&sha(bytes), expected)) return error.S2MerchantPackageMismatch;
    const p = try zon.parseWire(Packet, a, bytes, .{});
    errdefer p.deinit();
    const v = &p.value;
    if (allow_modified) {
        try v.verifyInner("", true, true);
    } else if (regional) {
        try v.verifyRegional(catalogue.content_sha256);
    } else {
        try v.verify();
    }
    if (!allow_modified) {
        if (!eq(v.executable_sha256, exe) or !eq(exe, catalogue.executable_sha256) or !eq(v.item_catalogue_sha256, catalogue.content_sha256)) return error.S2MerchantDiscSourceMismatch;
        if (!eq(v.event_packet_sha256, event_hash) or !eq(v.scene_sources_sha256, &sha(evidence))) return error.S2MerchantFieldMismatch;
    }
    const ledger = try zon.parseWire(Evidence, scratch, evidence, .{ .ignore_unknown_fields = true });
    defer ledger.deinit();
    if (!eq(ledger.value.schema, "suikoden2-scene-sources/1") or !eq(ledger.value.scope, v.scope) or ledger.value.overlays.len != v.areas.len) return error.S2MerchantFieldMismatch;
    for (v.areas, ledger.value.overlays) |area, src| {
        if (!eq(area.id, src.id) or src.region != area.region or src.area != area.area or (!allow_modified and (src.lba != area.lba or src.bytes != area.bytes or !eq(area.sha256, src.sha256))) or
            ((src.registered and src.region < 11) != (area.loader_flag != null))) return error.S2MerchantFieldMismatch;
        for (area.resources) |r| if (r.shelf) |s| {
            for (s.primary) |key| if (catalogue.named(key.category, key.index) == null) return error.UnboundS2ShelfItem;
        };
        for (area.sites) |s| {
            const target = for (src.scenes) |sc| {
                if (sc.logical == s.scene) break sc;
            } else return error.S2MerchantFieldMismatch;
            if (s.event >= target.event_count or (target.room_id != null) != (s.room_id != null)) return error.S2MerchantFieldMismatch;
            if (s.room_id) |id| {
                if (!eq(id, target.room_id.?)) return error.S2MerchantFieldMismatch;
                const room = events.findRoom(id) orelse return error.S2MerchantFieldMismatch;
                if (!eq(room.area_id, area.id) or room.region != area.region or room.area != area.area or room.scene_index != s.scene or s.event >= room.events.len or (!allow_modified and !matches(room.events[s.event].script_hex, s))) return error.S2MerchantFieldMismatch;
            } else {
                if (s.event >= target.withheld.len) return error.S2MerchantFieldMismatch;
                const held = target.withheld[s.event];
                if (held.ordinal != s.event or (!allow_modified and (held.script_offset != s.script_offset or !matches(held.script_hex, s)))) return error.S2MerchantFieldMismatch;
            }
        }
    }
    return p;
}

// Independent original-source fingerprints for the supported US revision.
// Only hashes are in source. A narrow export need not read 233 unrelated
// overlays just to prevent restamped or invented shelf rows and inn rates.
fn sourceStamp(id: []const u8) ?[]const u8 {
    for (area_sources) |pair| if (eq(pair[0], id)) return pair[1];
    return null;
}
const program_stamp = "8d3ddeb8b345d75399108a3c0c4a71264a8ab7eedc86728a5fb8cca52cc8a025";
const area_sources = [_][2][]const u8{
    .{ "VA03", "3a94820d4ef613f98fb4d0ec92a87d70d7593921a6b74dc33a299b242a4d50f0" },
    .{ "VB03", "797d78574b46ee8e773187bbce0b5e5eb354364b01a6d1f61dbc3ab3afff7f8c" },
    .{ "VB04", "5b08d22ad6e063ca55d625285d7fe2db33316af44c1e34268615302ff0ea9f2c" },
    .{ "VB05", "4e06afb312290e1ec22ba58319c77a4175f57727d67e5d3fa42a597d1e7c4f24" },
    .{ "VB06", "36d6e12a442c4417acd355674d804ddf4575433b8ab58183f9df0b14b0333074" },
    .{ "VB14", "70378dc7402ed8fc5c33ce6163b4f9c8137b593b0b543fbb2848c9e24c4f5fec" },
    .{ "VB18", "00f907f2241879a83fdfd2057ff80505ab28d4d51cb246bb3332ea2d86262556" },
    .{ "VB21", "4086e29c9d4b585c088c25e6cceaf0ca2a37477b684f7b7a7761de08dca2388d" },
    .{ "VC04", "bf0da7507b92df13739cf2def53274369ae05c2320563097758cfef0d3af1892" },
    .{ "VC06", "815a61f2628e9e37018e2911513828f474f09a8b2f29d16ec4274dceeba4cc2b" },
    .{ "VC21", "e8d6bf6cd0ef4859794f08ec2f1ccf0a87cfbb1204cff1eb1abf927bc20471f5" },
    .{ "VC22", "d73b92d9478c68e373bfd8e36b1eee222c4046eef485720c0d8855e387da73f8" },
    .{ "VD01", "f580b574c34c4bc23f62c112b8ce6b5e0c8e1efb37a1c15bb26dee10011eb713" },
    .{ "VD17", "8e7c489468ea569134b15d28049ba4d9ec431d915c71b45aaca263dbc811e82d" },
    .{ "VD19", "c3a904d1cbb77c236723a631974cfa69275bf2275e90705adce97113e6e31f9e" },
    .{ "VE02", "b56c97a5abb6c726beb9385f417c32e14103c8e31ee016d7517778ae44b56a34" },
    .{ "VE07", "e93f3eddd011344c4eb9bdd362bff81df3ef4c6de23aac81b3fcdc1b8d7d6d6c" },
    .{ "VE10", "09e27dc7707bdedd729bbdb69d7b83d9fd30a0fd8973038ceba4b137f60f7b0f" },
    .{ "VE17", "382ab1c6b51e0e165a41bb5185fd1062ef4d493a9ae04987f10c20e47b1b46fa" },
    .{ "VF01", "114b1acf08a54bd4549b5b340b8e6cb8741b8a41565177236213c8f1e730e431" },
    .{ "VF03", "fbcdd75922a7e205b12938c38c1965317d0a63afe1da2b4d88436ea2fd8c9d67" },
    .{ "VF05", "46f5a8571a17ec789c10e8f55239a72cfb202c592c18098129b0466dcf860323" },
    .{ "VG06", "cc8e38886a9b7924b36d9df9055f8d32e25266190c6adc617f0364580e1b84c4" },
    .{ "VG07", "6a2ad41bf43c7156ceaa0ac208eeb0f0b2bed14cc9d570349d82cd60e215e8fb" },
    .{ "VG08", "dcff8e160d14c3935d70747241ecc50f0c824d68ec974dc879ee18d2048b287b" },
    .{ "VG13", "9d253edd01e4eb3e0ed48f1bd58b792e735d923cf2b389da036e2072cb530cfb" },
    .{ "VH02", "e09315c6561a1f2859035c00deca236b9a0123ab548aaae74642dd779622f904" },
    .{ "VH03", "676d7c9bb6e27bed2926d4fcaec18904a3f6252fb1dba4a84b3a5ececc3eefc4" },
    .{ "VH05", "43eebfac8673be78a7bfeb73eed171df728b2c7d4af1c2a1d42b68ef0442ec78" },
    .{ "VH06", "b89446d3c1aa3d1f85a5334debaed66a686d8fe12eeb556a55168924ddfd6c77" },
    .{ "VH11", "e5d5af401d2600ce6694212e3107d6a2d993b33a6811a96887fcde99be872725" },
    .{ "VH14", "1f4c4ee8a598143e7207ae973dc939ab60bb888c30cc6d1fc9355164812e1ccf" },
    .{ "VH16", "c858031927112228dd226b7a73790268bfcb4c75f0b5d76a07fdb27d80ac2048" },
    .{ "VH17", "1567885dbf1011d72cdee713b246122de684e97102f9ac726c0b95f861b40aa8" },
    .{ "VI01", "7d5e9438bb73f55f81e49042a68674a9d76c15f1ff07fa67caa01875ff4e2497" },
    .{ "VI02", "3b4f342b81efa8deb3de90c35fbf31fc97378917d95b9beaf3628ff21ff5e519" },
    .{ "VI12", "31d5fbad99107f36a250cafae3f66595575a774fc7258de0d288fc72378ac7ea" },
    .{ "VJ17", "e268f728ccf59fc5be0351a37ae5dac47dce47989cf046af4bff66970b466bf0" },
    .{ "VK02", "8f66f56dd4388780068f8ee6b8e2c95194b712ab1f73da03e0fa10ac0e5de326" },
    .{ "VK08", "b2e26277d95189a5b3fbcc534a7b7aa7b4d44504c8677089aa5a4c31bad4a447" },
    .{ "VK31", "f2fd738a2819735ccf7b14ecc1e6120883011e0d3a658c15e7481e4c607bcc19" },
};
