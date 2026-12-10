//! Identify a PS1 release from files on the selected disc. Both NA revisions
//! boot SLUS_002.92. File hashes survive a BIN-to-ISO conversion or a new LBA.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");

pub const Id = enum { north_america_1_1, north_america_1_0, europe, japan_1_1 };

pub const Profile = struct {
    id: Id,
    boot_path: []const u8,
    boot_sha256: *const [64]u8,
    main_sha256: *const [64]u8,
};

/// The English MAIN data tables used by the party and equipment compilers move
/// together. Embedded pointers are already linked and are followed as read.
pub const PartyLayout = struct {
    main_table_shift: u32,

    pub const reference: PartyLayout = .{ .main_table_shift = 0 };

    pub fn table(self: PartyLayout, comptime reference_address: u32) u32 {
        return reference_address + self.main_table_shift;
    }

    pub fn forRelease(id: Id) !PartyLayout {
        return switch (id) {
            .north_america_1_1 => reference,
            .europe => .{ .main_table_shift = 0x34 },
            .north_america_1_0 => .{ .main_table_shift = 0x45A4 },
            .japan_1_1 => error.UnsupportedJapanesePartyTables,
        };
    }
};

/// Boot UI uploads and MAIN world-directory consumers.
/// Each field is measured in its own executable; their link shifts differ.
pub const RoomLayout = struct {
    ui_upload_pair: u32 = 0x800114F8,
    window_uv: u32 = 0x80171F20,
    river_code_shift: u32 = 0,
    graphics_code_shift: u32 = 0,
    loader_pair: u32 = 0x80130F54,
    master_table: u32 = 0x80163D64,
    mode1_table: u32 = 0x8016F3B4,
    point_table: u32 = 0x80170064,

    pub fn forRelease(id: Id) !RoomLayout {
        return switch (id) {
            .north_america_1_1 => .{},
            .europe => .{
                .ui_upload_pair = 0x8001150C,
                .window_uv = 0x80171F54,
                .river_code_shift = 0x68,
                .graphics_code_shift = 0x30,
                .loader_pair = 0x80130F88,
                .master_table = 0x80163D98,
                .mode1_table = 0x8016F3E8,
                .point_table = 0x80170098,
            },
            .north_america_1_0 => .{
                .ui_upload_pair = 0x8001155C,
                .window_uv = 0x80176494,
                .river_code_shift = 0x1B0,
                .graphics_code_shift = 0x1EC,
                .loader_pair = 0x801309F4,
                .master_table = 0x80168308,
                .mode1_table = 0x80173958,
                .point_table = 0x80174608,
            },
            .japan_1_1 => error.UnsupportedJapaneseRoomLayout,
        };
    }
};

/// Measured MAIN.EXE table and code-region link shifts across English releases.
/// `data_shift` covers 0x80163A00..0x80171100; `late_data_shift` covers
/// 0x80171400..0x80171FFF.
pub const MainLayout = struct {
    id: Id = .north_america_1_1,
    early_table_shift: i32 = 0,
    field_table_shift: i32 = 0,
    data_shift: u32 = 0,
    late_data_shift: u32 = 0,
    sine_table_shift: u32 = 0,
    sound_code_shift: u32 = 0,
    sound_loader_shift: u32 = 0,
    refill_code_shift: u32 = 0,
    shop_code_shift: u32 = 0,
    mid_battle_code_shift: u32 = 0,
    battle_code_shift: u32 = 0,
    field_early_code_shift: i32 = 0,
    field_code_shift: i32 = 0,
    late_code_shift: i32 = 0,
    gameover_request_offset: u32 = 0x14E8,
    gameover_dispatch_lo: u16 = 0x4FE0,
    spu_pitch_table: u32 = 0x80178424,
    sin_cos_table: u32 = 0x801725BC,
    bss_shift: u32 = 0,
    battle_context_pointer: u32 = 0x8017BE3C,

    pub const reference: MainLayout = .{};

    pub fn earlyTable(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.early_table_shift);
    }

    pub fn fieldTable(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.field_table_shift);
    }

    pub fn data(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.data_shift;
    }

    pub fn lateData(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.late_data_shift;
    }

    pub fn sineData(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.sine_table_shift;
    }

    pub fn soundCode(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.sound_code_shift;
    }

    pub fn refillCode(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.refill_code_shift;
    }

    pub fn shopCode(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.shop_code_shift;
    }

    pub fn midBattleCode(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.mid_battle_code_shift;
    }

    pub fn battleCode(self: MainLayout, reference_address: u32) u32 {
        return reference_address + self.battle_code_shift;
    }

    pub fn fieldEarlyCode(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.field_early_code_shift);
    }

    pub fn fieldCode(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.field_code_shift);
    }

    pub fn lateCode(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.late_code_shift);
    }

    pub fn forRelease(id: Id) !MainLayout {
        return switch (id) {
            .north_america_1_1 => reference,
            .europe => .{
                .id = .europe,
                .early_table_shift = -4,
                .field_table_shift = -4,
                .data_shift = 0x34,
                .late_data_shift = 0x34,
                .sine_table_shift = 0x34,
                .sound_code_shift = 0x30,
                .sound_loader_shift = 0x68,
                .refill_code_shift = 0x68,
                .shop_code_shift = 0x68,
                .mid_battle_code_shift = 0x68,
                .battle_code_shift = 0x68,
                .field_early_code_shift = 0x34,
                .field_code_shift = 0x34,
                .late_code_shift = 0x34,
                .gameover_request_offset = 0x14E0,
                .gameover_dispatch_lo = 0x5010,
                .spu_pitch_table = 0x80178458,
                .sin_cos_table = 0x801725F0,
                .bss_shift = 0x34,
                .battle_context_pointer = 0x8017BE70,
            },
            .north_america_1_0 => .{
                .id = .north_america_1_0,
                .early_table_shift = 0,
                .field_table_shift = -0x18,
                .data_shift = 0x45A4,
                .late_data_shift = 0x4574,
                .sine_table_shift = 0x4680,
                .sound_code_shift = 0x1EC,
                .sound_loader_shift = 0x1EC,
                .refill_code_shift = 0x1E4,
                .shop_code_shift = 0x1CC,
                .mid_battle_code_shift = 0x1C8,
                .battle_code_shift = 0x1B0,
                .field_early_code_shift = -0x560,
                .field_code_shift = -0x5AC,
                .late_code_shift = -0x600,
                .gameover_request_offset = 0x14D0,
                .gameover_dispatch_lo = 0x51CC,
                .spu_pitch_table = 0x8017B970,
                .sin_cos_table = 0x80176C3C,
                .bss_shift = 0x354C,
                .battle_context_pointer = 0x8018157C,
            },
            .japan_1_1 => error.UnsupportedJapaneseMainLayout,
        };
    }
};

pub const vb6_path = "DATA/02_AREA.B/VB6.BIN";
pub const FilePin = struct { size: usize, sha256: *const [64]u8 };

pub fn vb6Pin(id: Id) FilePin {
    return switch (id) {
        .north_america_1_1, .europe => .{ .size = 458655, .sha256 = "3f67b5fe69b6fd591a1e7ebab5934cf7ceab6b7f5bdb1f090146b51ce3fc1f6a" },
        .north_america_1_0 => .{ .size = 458503, .sha256 = "c08bcd6a016f83c77d46b86fe05d28056bd72ed077031cda5ce9bd2b6b59137e" },
        .japan_1_1 => .{ .size = 455959, .sha256 = "3012ae6ff1cd4533e483be6e09cacfb98f2139e7128a7d37f197e78af8a9642f" },
    };
}

pub const SourceFile = struct { entry: catalog.CatalogEntry, data: []u8 };

/// The caller owns the bytes. The entry path belongs to the catalog.
pub fn readPinned(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, path: []const u8, pin: FilePin, id: Id) !SourceFile {
    const entry = try catalog.findEntry(entries, path);
    if (entry.size != pin.size) {
        std.log.err("{s} at LBA {d} has {d} bytes. Expected {d} for {t}.", .{ path, entry.lba, entry.size, pin.size, id });
        return error.SourceSizeMismatch;
    }
    const data = try image.extract(io, allocator, entry.lba, entry.size);
    errdefer allocator.free(data);
    const digest = catalog.sha256Hex(data);
    if (!std.mem.eql(u8, &digest, pin.sha256)) {
        std.log.err("{s} at LBA {d} has SHA-256 {s}. Expected {s} for {t}.", .{ path, entry.lba, &digest, pin.sha256, id });
        return error.SourceDigestMismatch;
    }
    return .{ .entry = entry, .data = data };
}

// Whole ISO files, including their PS-X EXE headers. Independent measurements
// are in kit/data/reports/disc_adapter_feasibility.json.
const profiles = [_]Profile{
    .{
        .id = .north_america_1_1,
        .boot_path = "SLUS_002.92",
        .boot_sha256 = "68a41f0228ae1fca8cb8b39f29dfed552f1305a3c86a686917290124e77f131d",
        .main_sha256 = "439a166609dab8cde26249bd7661a835e4d55e79bb37a964761c981524e89d95",
    },
    .{
        .id = .north_america_1_0,
        .boot_path = "SLUS_002.92",
        .boot_sha256 = "ba298d28501bb819a000138678ab05602b06a55362803c430dc82995aa6324b2",
        .main_sha256 = "8b810e7de4e9db0a96aa27686ee492bbfce07c28968bfbd76853698ceb56140d",
    },
    .{
        .id = .europe,
        .boot_path = "SLES_005.27",
        .boot_sha256 = "6a18777e61cfcc31aaa8136f696ec9761b656ceceeac9e37de3dd1986b465539",
        .main_sha256 = "6e41bd8ad7b0593641d82fc8d149367304028de5d6334f8e8a88badf6e6c0221",
    },
    .{
        .id = .japan_1_1,
        .boot_path = "SLPM_860.17",
        .boot_sha256 = "7b158e0f4dabfb92e28362a1717ea006bbabde9a6e48e39ec52ec2fae11aacad",
        .main_sha256 = "705d275e009a3120a03eee422771d2655325412817f8c3eb2126ab094ec6a93c",
    },
};

pub fn profileFor(id: Id) *const Profile {
    for (&profiles) |*profile| if (profile.id == id) return profile;
    unreachable;
}

fn bootPath(config: []const u8) ![]const u8 {
    const prefix = "cdrom:\\";
    var path: ?[]const u8 = null;
    var lines = std.mem.tokenizeAny(u8, config, "\r\n");
    while (lines.next()) |line| {
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..equals], " \t"), "BOOT")) continue;
        const value = std.mem.trim(u8, line[equals + 1 ..], " \t");
        if (path != null or !std.ascii.startsWithIgnoreCase(value, prefix)) return error.InvalidSystemCnf;
        const target = value[prefix.len..];
        const name = std.mem.cutSuffix(u8, target, ";1") orelse target;
        if (name.len == 0 or std.mem.indexOfAny(u8, name, ";/\\\x00") != null) return error.InvalidSystemCnf;
        path = name;
    }
    return path orelse error.InvalidSystemCnf;
}

fn fileDigest(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entry: catalog.CatalogEntry) ![64]u8 {
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var offset: u64 = 0;
    while (offset < entry.size) {
        const n = @min(entry.size - offset, 64 * disc.logical_payload_bytes);
        const bytes = try image.extract(io, allocator, entry.lba + offset / disc.logical_payload_bytes, n);
        defer allocator.free(bytes);
        hash.update(bytes);
        offset += n;
    }
    return std.fmt.bytesToHex(hash.finalResult(), .lower);
}

fn match(path: []const u8, boot: [64]u8, main: [64]u8) !*const Profile {
    for (&profiles) |*profile| {
        if (std.mem.eql(u8, path, profile.boot_path) and
            std.mem.eql(u8, &boot, profile.boot_sha256) and
            std.mem.eql(u8, &main, profile.main_sha256)) return profile;
    }
    return error.UnknownPs1Release;
}

pub fn bootEntry(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !catalog.CatalogEntry {
    const entry = try catalog.findEntry(entries, "SYSTEM.CNF");
    if (entry.size > disc.logical_payload_bytes) return error.InvalidSystemCnf;
    const config = try image.extract(io, allocator, entry.lba, entry.size);
    defer allocator.free(config);
    const path = try std.ascii.allocUpperString(allocator, try bootPath(config));
    defer allocator.free(path);
    return catalog.findEntry(entries, path);
}

fn recognize(image: *disc.Image, boot_path: []const u8, boot: [64]u8, main: [64]u8) !*const Profile {
    return match(boot_path, boot, main) catch |err| {
        std.log.err("Unrecognized PS1 executable pair in {s}. {s} SHA-256 {s}, MAIN.EXE SHA-256 {s}", .{ image.path, boot_path, &boot, &main });
        return err;
    };
}

pub fn identify(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !*const Profile {
    const entry = try bootEntry(io, allocator, image, entries);
    const boot = try fileDigest(io, allocator, image, entry);
    const main = try fileDigest(io, allocator, image, try catalog.findEntry(entries, "MAIN.EXE"));
    return recognize(image, entry.path, boot, main);
}

pub const Executables = struct {
    profile: *const Profile,
    boot: catalog.ExeImage,
    main: catalog.ExeImage,

    pub fn deinit(self: Executables, allocator: std.mem.Allocator) void {
        allocator.free(self.boot.file);
        allocator.free(self.main.file);
    }
};

pub const Probe = struct {
    boot_path: []const u8,
    boot: catalog.ExeImage,
    main: catalog.ExeImage,

    pub fn known(self: Probe) ?*const Profile {
        return match(self.boot_path, self.boot.file_sha256, self.main.file_sha256) catch null;
    }
};

/// Read the executable pair once, including for inspection of unknown editions.
pub fn probe(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Probe {
    const entry = try bootEntry(io, allocator, image, entries);
    const boot = try catalog.loadExe(io, allocator, image, entry, catalog.slus_base);
    errdefer allocator.free(boot.file);
    const main = try catalog.loadExe(io, allocator, image, try catalog.findEntry(entries, "MAIN.EXE"), catalog.main_base);
    return .{ .boot_path = entry.path, .boot = boot, .main = main };
}

pub fn executables(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Executables {
    const pair = try probe(io, allocator, image, entries);
    errdefer allocator.free(pair.boot.file);
    errdefer allocator.free(pair.main.file);
    return .{ .profile = try recognize(image, pair.boot_path, pair.boot.file_sha256, pair.main.file_sha256), .boot = pair.boot, .main = pair.main };
}

test "PS1 release reads one boot directive from SYSTEM.CNF" {
    try std.testing.expectEqualStrings("SLES_005.27", try bootPath("TCB = 4\r\n Boot\t= CDROM:\\SLES_005.27;1 \r\n"));
    try std.testing.expectError(error.InvalidSystemCnf, bootPath("BOOT2 = cdrom:\\OTHER;1"));
    try std.testing.expectError(error.InvalidSystemCnf, bootPath("BOOT = cdrom:\\A;1\nBOOT = cdrom:\\B;1"));
}

test "PS1 release requires matching boot path and both executable fingerprints" {
    for (profiles) |p| try std.testing.expectEqual(p.id, (try match(p.boot_path, p.boot_sha256.*, p.main_sha256.*)).id);
    const first = profiles[0];
    const other = profiles[1];
    try std.testing.expectEqualStrings(first.boot_path, other.boot_path);
    try std.testing.expectError(error.UnknownPs1Release, match(first.boot_path, first.boot_sha256.*, other.main_sha256.*));
    try std.testing.expectError(error.UnknownPs1Release, match(profiles[2].boot_path, first.boot_sha256.*, first.main_sha256.*));
}
