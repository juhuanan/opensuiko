//! SEC status icon data and a bounded lifetime for its portable VRAM claims.
//! The caller supplies the live allocation maps, not assumptions about retail
//! state or copies of an opening battle's allocations.
const std = @import("std");
const Sha = std.crypto.hash.sha2.Sha256;

pub const filename = "sec-status.bin";
pub const byte_count = 16_512;
pub const Rect = struct { x: u16, y: u16, w: u16, h: u16 };
pub const Manifest = struct {
    section: u32 = 0x254a0,
    flags: u8 = 0x42,
    pages: u8 = 1,
    slot: u8 = 76,
    plane: u32 = 0x23f2c,
    palettes: [2]u32 = .{ 0x24fa0, 0x24fe0 },
    rect: Rect = .{ .x = 896, .y = 256, .w = 64, .h = 128 },

    pub fn validate(m: *const Manifest) !void {
        if (!std.meta.eql(m.*, Manifest{})) return error.UnboundS2StatusSheet;
    }
};
pub const hashes = [3][]const u8{
    "ae74a60cd8ae61d2fe0a85647e813ffd07a82761156a4bd7068d0679b90736ea",
    "8114a34d033d5d60efe7959dc3b46cecd7703e456ae97a0c6b8177370fc07d5c",
    "204aa127ec45406febeef4e96716e3dac1f45c78491a5f3e161329a129ed2675",
};
const store_hash = "f966f62289c0431544a480261205c718bf9aeed8550bc52906885f84e961dd6a";
const offsets = [4]usize{ 0, 16_384, 16_448, byte_count };

fn hash(bytes: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    Sha.hash(bytes, &digest, .{});
    return digest;
}
fn matches(digest: [32]u8, expected: []const u8) bool {
    return std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), expected);
}

pub const Ready = struct {
    manifest: *const Manifest,
    bytes: []const u8,

    pub fn open(manifest: *const Manifest, bytes: []const u8) !Ready {
        try manifest.validate();
        if (bytes.len != byte_count or !matches(hash(bytes), store_hash)) return error.InvalidS2StatusWords;
        return .{ .manifest = manifest, .bytes = bytes };
    }

    // On success caller owns bytes; keep both the bytes and manifest alive
    // through the same visit's release. Bytes from open() remain borrowed.
    pub fn load(manifest: *const Manifest, io: std.Io, battle_dir: std.Io.Dir, allocator: std.mem.Allocator) !Ready {
        const bytes = try battle_dir.readFileAlloc(io, filename, allocator, .limited(byte_count + 1));
        errdefer allocator.free(bytes);
        return open(manifest, bytes);
    }

    fn words(r: *const Ready, which: usize) ![]const u8 {
        if (r.bytes.len != byte_count) return error.InvalidS2StatusWords;
        const b = r.bytes[offsets[which]..offsets[which + 1]];
        if (!matches(hash(b), hashes[which])) return error.InvalidS2StatusWords;
        return b;
    }
};

pub const record_filename = "sec-record-pages.bin";
pub const record_page_bytes = 8_192;
pub const record_byte_count = 2 * record_page_bytes;

pub const RecordPage = struct { slot: u8, container: u32, payload_bytes: u32, rect: Rect };
pub const RecordManifest = struct {
    table: u32 = 0x26ab4,
    pages: [2]RecordPage = .{
        .{ .slot = 76, .container = 0x25670, .payload_bytes = 2_906, .rect = .{ .x = 896, .y = 256, .w = 32, .h = 128 } },
        .{ .slot = 77, .container = 0x261d0, .payload_bytes = 2_268, .rect = .{ .x = 928, .y = 256, .w = 32, .h = 128 } },
    },

    pub fn validate(m: *const RecordManifest) !void {
        if (!std.meta.eql(m.*, RecordManifest{})) return error.UnboundS2RecordPages;
    }
};
const record_hashes = [2][]const u8{
    "e89167ce2fb400d289839767cc653ef6f3aaa87b8fc42af4bd8e63ab8dfc63d9",
    "3c2e3001f9dfd920a671a1620733d4bf9a07821ec931c2635725c641bc3c8660",
};
const record_store_hash = "177280c06b9dacba9343670d0f1ae479e5149cab9c04e425eb0ca30095a68132";

pub const RecordInstall = union(enum) {
    occupied: u8,
    installed: struct { slot: u8, rect: Rect, hash: [32]u8 },
};

pub const RecordReady = struct {
    manifest: *const RecordManifest,
    bytes: []const u8,

    pub fn open(manifest: *const RecordManifest, bytes: []const u8) !RecordReady {
        try manifest.validate();
        if (bytes.len != record_byte_count or !matches(hash(bytes), record_store_hash))
            return error.InvalidS2RecordWords;
        return .{ .manifest = manifest, .bytes = bytes };
    }

    pub fn load(manifest: *const RecordManifest, io: std.Io, battle_dir: std.Io.Dir, allocator: std.mem.Allocator) !RecordReady {
        const bytes = try battle_dir.readFileAlloc(io, record_filename, allocator, .limited(record_byte_count + 1));
        errdefer allocator.free(bytes);
        return open(manifest, bytes);
    }

    /// SEC 3F3C4 and 3F460 separately call SLUS 763E0. 7625C
    /// returns -1 for an unrelated occupied slot, without touching VRAM.
    /// A write/backend failure after a claim is terminal for this receipt:
    /// do not refire a partially completed native call.
    pub fn install(r: *const RecordReady, owner: anytype, slot: u8, s: *Session, backing: *Backing, resource: anytype, read: anytype, lease: anytype) !RecordInstall {
        if (@as(*const anyopaque, @ptrCast(owner)) != lease.owner or !owner.ownsSecondPage(slot, s)) return error.StaleS2RecordPages;
        const f = if (s.released) |*f| f else return error.UnreleasedS2StatusPages;
        const surface = backing.surface orelse return error.UnboundS2StatusBacking;
        if (!resource.isCompletedFor(read, lease) or s.pending != null or f.session != s or f.backing != backing or
            backing.claim != null or backing.owner != lease.owner or backing.visit != lease.visit or backing.generation != lease.generation or
            f.issue != lease.issue or backing.last_issue != lease.issue or f.program != @as(*const anyopaque, @ptrCast(resource.packet)) or
            f.read != @as(*const anyopaque, @ptrCast(read)) or !std.meta.eql(f.surface, surface) or f.failed or
            f.next >= 2 or slot != 76 + f.next)
            return error.StaleS2RecordPages;
        const manifest = if (resource.packet.record_pages) |*m| m else return error.UnboundS2RecordPages;
        if (manifest != r.manifest or (f.record != null and f.record.? != r)) return error.StaleS2RecordPages;
        try manifest.validate();
        const pages = if (backing.occupied_pages) |*p| p else return error.UnboundS2StatusBacking;
        const i = f.next;
        const bitmask = bit(slot);
        if (r.bytes.len != record_byte_count) return error.InvalidS2RecordWords;
        const word_bytes = r.bytes[@as(usize, i) * record_page_bytes ..][0..record_page_bytes];
        if (!matches(hash(word_bytes), record_hashes[i])) return error.InvalidS2RecordWords;
        f.record = r;
        f.next += 1;
        if (pages[slot / 32] & bitmask != 0) return .{ .occupied = slot };
        pages[slot / 32] |= bitmask;
        f.failed = true;
        const rect = manifest.pages[i].rect;
        const seen = try surface.blit(surface.ptr, rect, word_bytes);
        if (!matches(seen, record_hashes[i])) return error.S2RecordWriteMismatch;
        f.failed = false;
        return .{ .installed = .{ .slot = slot, .rect = rect, .hash = seen } };
    }
};

pub const Surface = struct {
    ptr: *anyopaque,
    blit: *const fn (*anyopaque, Rect, []const u8) anyerror![32]u8,

    pub fn words(backend: anytype) Surface {
        const T = @TypeOf(backend.*);
        return .{ .ptr = backend, .blit = struct {
            fn run(raw: *anyopaque, r: Rect, b: []const u8) anyerror![32]u8 {
                const dst: *T = @ptrCast(@alignCast(raw));
                if (dst.words.len != 1024 * 512 or @as(u32, r.x) + r.w > 1024 or @as(u32, r.y) + r.h > 512 or
                    b.len != @as(usize, r.w) * r.h * 2) return error.UnboundS2StatusBacking;
                try dst.uploadRect(r.x, r.y, r.w, r.h, b);
                var seen = Sha.init(.{});
                for (0..r.h) |y| for (0..r.w) |x| {
                    var value: [2]u8 = undefined;
                    std.mem.writeInt(u16, &value, dst.getWord(r.x + x, r.y + y), .little);
                    seen.update(&value);
                };
                return seen.finalResult();
            }
        }.run };
    }
};

// Backing is stable owner storage for the duration of the borrow. Absent maps
// are unbound legacy, not empty VRAM; explicit maps attest PORT residency only.
pub const Backing = struct {
    surface: ?Surface,
    occupied_pages: ?[3]u32,
    occupied_cluts: ?[5]u32,
    owner: *const anyopaque,
    visit: u64,
    generation: u64,
    claim: ?*const Session = null,
    last_issue: u64 = 0,
};

fn bit(id: u8) u32 {
    return @as(u32, 1) << @intCast(id % 32);
}
const page_pair = bit(76) | bit(77);

fn reserveClut(mask: *[5]u32) !u8 {
    for (0..160) |n| {
        const id: u8 = @intCast(n);
        if (mask[id / 32] & bit(id) != 0) continue;
        mask[id / 32] |= bit(id);
        return id;
    }
    return error.NoS2StatusClutSpace;
}
fn clutRect(id: u8) Rect {
    return if (id < 128)
        .{ .x = @as(u16, id & 3) * 64, .y = 480 + @as(u16, id / 4), .w = 32, .h = 1 }
    else
        .{ .x = 256, .y = 480 + @as(u16, id - 128), .w = 32, .h = 1 };
}

pub const Installed = struct {
    session: *const Session,
    backing: *const Backing,
    issue: u64,
    slot: u8,
    rect: Rect,
    palettes: [2]u8,
    hash: [32]u8,
};

const Pending = struct {
    backing: *Backing,
    ready: *const Ready,
    surface: Surface,
    program: *const anyopaque,
    read: *const anyopaque,
    issue: u64,
    palettes: [2]u8,
    registered: usize = 0,
    installed: ?Installed = null,
};

const Released = struct {
    session: *const Session,
    backing: *Backing,
    surface: Surface,
    program: *const anyopaque,
    read: *const anyopaque,
    issue: u64,
    next: u8 = 0,
    record: ?*const RecordReady = null,
    failed: bool = false,
};

pub const Session = struct {
    pending: ?Pending = null,
    released: ?Released = null,

    fn owner(backing: *const Backing, resource: anytype, read: anytype, lease: anytype) !Surface {
        if (!resource.isCompletedFor(read, lease) or backing.owner != lease.owner or
            backing.visit != lease.visit or backing.generation != lease.generation or
            backing.last_issue >= lease.issue) return error.StaleS2StatusSheet;
        return backing.surface orelse error.UnboundS2StatusBacking;
    }

    fn bound(s: *Session, resource: anytype, read: anytype, lease: anytype) !*Pending {
        const p = if (s.pending) |*p| p else return error.UnpreparedS2StatusSheet;
        const backing = p.backing;
        const surface = try owner(backing, resource, read, lease);
        if (backing.claim != s or !std.meta.eql(surface, p.surface) or p.issue != lease.issue or
            p.program != @as(*const anyopaque, @ptrCast(resource.packet)) or p.read != @as(*const anyopaque, @ptrCast(read)))
            return error.StaleS2StatusSheet;
        const manifest = if (resource.packet.status_sheet) |*m| m else return error.UnboundS2StatusSheet;
        if (manifest != p.ready.manifest) return error.UnboundS2StatusSheet;
        try manifest.validate();
        const pages = backing.occupied_pages orelse return error.UnboundS2StatusBacking;
        const cluts = backing.occupied_cluts orelse return error.UnboundS2StatusBacking;
        if (pages[2] & page_pair != page_pair) return error.StaleS2StatusSheet;
        for (p.palettes) |id| if (cluts[id / 32] & bit(id) == 0) return error.StaleS2StatusSheet;
        return p;
    }
    /// 4BF18/C8D14: two dynamic CLUT uploads with readback on the same surface.
    /// A caller must free any formerly resident page pair through its actual
    /// owner before borrowing it. It cannot evict unrelated portable claims.
    pub fn prepareSecondStatus(s: *Session, backing: *Backing, ready: *const Ready, resource: anytype, read: anytype, lease: anytype) !void {
        const surface = try owner(backing, resource, read, lease);
        const manifest = if (resource.packet.status_sheet) |*m| m else return error.UnboundS2StatusSheet;
        if (manifest != ready.manifest) return error.UnboundS2StatusSheet;
        try manifest.validate();
        if (s.pending == null) {
            if (backing.claim != null) return error.StaleS2StatusSheet;
            const pages = if (backing.occupied_pages) |*p| p else return error.UnboundS2StatusBacking;
            const cluts = if (backing.occupied_cluts) |*p| p else return error.UnboundS2StatusBacking;
            if (pages[2] & page_pair != 0) return error.OccupiedS2StatusPages;
            for (0..3) |i| _ = try ready.words(i);
            var proposed = cluts.*;
            const one = try reserveClut(&proposed);
            const two = try reserveClut(&proposed);
            cluts.* = proposed;
            pages[2] |= page_pair;
            backing.claim = s;
            s.pending = .{ .backing = backing, .ready = ready, .surface = surface, .program = resource.packet, .read = read, .issue = lease.issue, .palettes = .{ one, two } };
        }
        const p = try s.bound(resource, read, lease);
        if (p.backing != backing or p.ready != ready or p.registered == 2) return error.StaleS2StatusSheet;
        while (p.registered < 2) : (p.registered += 1) {
            const i = p.registered;
            const seen = try surface.blit(surface.ptr, clutRect(p.palettes[i]), try ready.words(i + 1));
            if (!matches(seen, hashes[i + 1])) return error.S2StatusWriteMismatch;
        }
    }
    /// 4C024/C8EAC: only the checked second poll installs the one page plane.
    pub fn installSecondStatus(s: *Session, resource: anytype, read: anytype, lease: anytype) !Installed {
        const p = try s.bound(resource, read, lease);
        if (p.registered != 2 or p.installed != null) return error.StaleS2StatusSheet;
        const m = p.ready.manifest;
        const seen = try p.surface.blit(p.surface.ptr, m.rect, try p.ready.words(0));
        if (!matches(seen, hashes[0])) return error.S2StatusWriteMismatch;
        const got = Installed{ .session = s, .backing = p.backing, .issue = p.issue, .slot = m.slot, .rect = m.rect, .palettes = p.palettes, .hash = seen };
        p.installed = got;
        return got;
    }
    /// The caller may call this only when its actual 4C190 close fires.
    /// The disposer frees ownership, never wipes old or new VRAM words.
    pub fn releaseSecondStatus(s: *Session, got: Installed, resource: anytype, read: anytype, lease: anytype) !void {
        const p = try s.bound(resource, read, lease);
        const installed = p.installed orelse return error.UnpreparedS2StatusSheet;
        if (!std.meta.eql(got, installed)) return error.StaleS2StatusSheet;
        const backing = p.backing;
        backing.occupied_pages.?[2] &= ~page_pair;
        for (p.palettes) |id| backing.occupied_cluts.?[id / 32] &= ~bit(id);
        backing.last_issue = p.issue;
        backing.claim = null;
        s.released = .{ .session = s, .backing = backing, .surface = p.surface, .program = p.program, .read = p.read, .issue = p.issue };
        s.pending = null;
    }
};

test "SEC status manifest and CLUT allocation fail closed" {
    var manifest: Manifest = .{};
    try manifest.validate();
    try std.testing.expectError(error.InvalidS2StatusWords, Ready.open(&manifest, ""));
    manifest.slot = 77;
    try std.testing.expectError(error.UnboundS2StatusSheet, Ready.open(&manifest, ""));
    var occupied: [5]u32 = @splat(0xffffffff);
    occupied[0] &= ~bit(6);
    occupied[4] &= ~bit(159);
    try std.testing.expectEqual(@as(u8, 6), try reserveClut(&occupied));
    try std.testing.expectEqual(@as(u8, 159), try reserveClut(&occupied));
    try std.testing.expectError(error.NoS2StatusClutSpace, reserveClut(&occupied));
    try std.testing.expectEqual(Rect{ .x = 256, .y = 511, .w = 32, .h = 1 }, clutRect(159));
}
