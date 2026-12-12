//! Identify a PS1 release from files on the selected disc. Both NA revisions
//! boot SLUS_002.92. File hashes survive a BIN-to-ISO conversion or a new LBA.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const text = @import("text.zig");

pub const Id = enum {
    north_america_1_1,
    north_america_1_0,
    europe,
    japan_1_1,
    japan_original,
    asia,

    pub fn isJapanese(self: Id) bool {
        return self == .japan_1_1 or self == .japan_original;
    }
};

pub const Profile = struct {
    id: Id,
    boot_path: []const u8,
    boot_sha256: *const [64]u8,
    main_sha256: *const [64]u8,

    /// Producers with edition-specific executable layouts must opt in separately.
    pub fn requireAdapter(self: *const Profile) !*const Profile {
        return self;
    }
};

/// The English MAIN data tables used by the party and equipment compilers move
/// together. Embedded pointers are already linked and are followed as read.
pub const PartyLayout = struct {
    id: Id = .north_america_1_1,
    main_table_shift: u32 = 0,

    pub const reference: PartyLayout = .{};

    pub fn table(self: PartyLayout, comptime reference_address: u32) u32 {
        if (self.id.isJapanese()) {
            const jp11 = comptime switch (reference_address) {
                0x80165890 => 0x8016823C, // weapon_blacksmith_ptr_va
                0x801659D0 => 0x8016837C, // sharpen_bonus_va
                0x80165B30 => 0x801684DC, // weapon_char_region_va
                0x80166000 => 0x80168904, // weapon_table_va
                0x80167658 => 0x80169C50, // item_ptr_table
                0x80167928 => 0x80169F20, // class_handlers_va
                0x801686CC => 0x8016AD40, // item_region_lo
                0x8016A0E0 => 0x8016C1BC, // item_region_hi / rune_name_count_word_va
                0x8016A0E4 => 0x8016C1C0, // rune_name_ptr_va
                0x8016A1B0 => 0x8016C27C, // rune_table_va
                0x8016AB68 => 0x8016CA9C, // rune_effect_kinds_va
                0x8016AF2C => 0x8016CE68, // sharpen_level_table_va
                0x8016CD0C => 0x8016ECE8, // unite_table_va
                0x8016D18C => 0x8016F068, // unite_ptr_va
                0x8016D340 => 0x8016F21C, // spell_name_ptr_va
                else => reference_address,
            };
            return jp11 + self.main_table_shift;
        }
        return reference_address + self.main_table_shift;
    }

    pub fn forRelease(id: Id) !PartyLayout {
        return switch (id) {
            .north_america_1_1 => reference,
            .asia => .{ .id = .asia },
            .europe => .{ .id = .europe, .main_table_shift = 0x34 },
            .north_america_1_0 => .{ .id = .north_america_1_0, .main_table_shift = 0x45A4 },
            .japan_1_1 => .{ .id = .japan_1_1 },
            .japan_original => .{ .id = .japan_original, .main_table_shift = 0x34FC },
        };
    }
};

/// Boot UI uploads and MAIN world-directory consumers.
/// Each field is measured in its own executable; their link shifts differ.
pub const RoomLayout = struct {
    id: Id = .north_america_1_1,
    ui_upload_pair: u32 = 0x800114F8,
    ui_palettes_pair: u32 = 0x800114F8 + 0x74,
    window_uv: u32 = 0x80171F20,
    river_code_shift: u32 = 0,
    lake_early_code_shift: u32 = 0,
    graphics_code_shift: u32 = 0,
    loader_pair: u32 = 0x80130F54,
    master_table: u32 = 0x80163D64,
    master_count: u32 = 344,
    mode1_table: u32 = 0x8016F3B4,
    point_table: u32 = 0x80170064,

    pub fn forRelease(id: Id) !RoomLayout {
        return switch (id) {
            .north_america_1_1 => .{},
            .asia => .{ .id = .asia },
            .europe => .{
                .id = .europe,
                .ui_upload_pair = 0x8001150C,
                .ui_palettes_pair = 0x8001150C + 0x74,
                .window_uv = 0x80171F54,
                .river_code_shift = 0x68,
                .lake_early_code_shift = 0x68,
                .graphics_code_shift = 0x30,
                .loader_pair = 0x80130F88,
                .master_table = 0x80163D98,
                .mode1_table = 0x8016F3E8,
                .point_table = 0x80170098,
            },
            .north_america_1_0 => .{
                .id = .north_america_1_0,
                .ui_upload_pair = 0x8001155C,
                .ui_palettes_pair = 0x8001155C + 0x74,
                .window_uv = 0x80176494,
                .river_code_shift = 0x1B0,
                .lake_early_code_shift = 0x1B0,
                .graphics_code_shift = 0x1EC,
                .loader_pair = 0x801309F4,
                .master_table = 0x80168308,
                .mode1_table = 0x80173958,
                .point_table = 0x80174608,
            },
            .japan_1_1 => .{
                .id = .japan_1_1,
                .ui_upload_pair = 0x8001140C,
                .ui_palettes_pair = 0x80011528,
                .window_uv = 0x80166704,
                .river_code_shift = 0x668C,
                .lake_early_code_shift = 0x6688,
                .graphics_code_shift = 0x34,
                .loader_pair = 0x80136DD0,
                .master_table = 0x8016675C,
                .master_count = 341,
                .mode1_table = 0x80171164,
                .point_table = 0x80171E14,
            },
            .japan_original => .{
                .id = .japan_original,
                .ui_upload_pair = 0x800114A8,
                .ui_palettes_pair = 0x800115D8,
                .window_uv = 0x80166704 + 0x34FC,
                .river_code_shift = 0x55F8,
                .lake_early_code_shift = 0x5684,
                .graphics_code_shift = 0xD8,
                .loader_pair = 0x80135B2C,
                .master_table = 0x8016675C + 0x34FC,
                .master_count = 341,
                .mode1_table = 0x80171164 + 0x34FC,
                .point_table = 0x80171E14 + 0x34FC,
            },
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
    war_return_state_slot: u32 = 0x8017DB24,

    pub const reference: MainLayout = .{};

    pub fn earlyTable(self: MainLayout, reference_address: u32) u32 {
        if (self.id == .japan_1_1) {
            return switch (reference_address) {
                0x800c0b70...0x800c0bff => reference_address + 0x4C,
                0x800c1414 => 0x800c1570,
                else => @intCast(@as(i64, reference_address) + self.early_table_shift),
            };
        }
        if (self.id == .japan_original) {
            return switch (reference_address) {
                0x800c0b70...0x800c0bff => reference_address + 0x4C,
                0x800c1414 => 0x800c1474,
                else => @intCast(@as(i64, reference_address) + self.early_table_shift),
            };
        }
        return @intCast(@as(i64, reference_address) + self.early_table_shift);
    }

    pub fn fieldTable(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.field_table_shift);
    }

    pub fn data(self: MainLayout, reference_address: u32) u32 {
        if (self.id.isJapanese()) {
            const extra: u32 = if (self.id == .japan_original) 0x34FC else 0;
            return extra + switch (reference_address) {
                0x80164400...0x80164600 => reference_address + 0x29F0,
                0x80164800...0x80165800 => reference_address + 0x29E0,
                0x80165890...0x80165B00 => reference_address + 0x29AC,
                0x8016B358 => 0x8016D2D0,
                0x8016B800...0x8016BC00 => reference_address + 0x1F74,
                0x8016C100...0x8016C830 => reference_address + 0x1F14,
                0x8016C834...0x8016CC00 => reference_address + 0x200C,
                0x8016CC1C => 0x8016EBF8,
                0x8016D200...0x8016D330 => reference_address + 0x1EDC,
                0x8016D700...0x8016D900 => reference_address + 0x13EC,
                0x8016F000...0x8016F100 => reference_address + 0x1DAC,
                0x8016F101...0x8016F300 => reference_address + 0x1DA8,
                0x8016F301...0x80171100 => reference_address + 0x1DB0,
                else => reference_address + 0x25F8,
            };
        }
        return reference_address + self.data_shift;
    }

    pub fn lateData(self: MainLayout, reference_address: u32) u32 {
        if (self.id.isJapanese()) {
            const jp11 = switch (reference_address) {
                0x80171400...0x80171A00 => reference_address + 0x18A0,
                0x80171B80...0x80171C00 => reference_address + 0x1878,
                0x80171C01...0x80171FFF => reference_address + 0x1870,
                else => reference_address + 0x18A0,
            };
            if (self.id == .japan_original) {
                return jp11 + if (reference_address >= 0x801718D0) @as(u32, 0x34B0) else 0x34B8;
            }
            return jp11;
        }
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
        if (self.id == .japan_1_1 and reference_address >= 0x80110000) {
            return reference_address + 0x6688;
        }
        if (self.id == .japan_original) {
            return switch (reference_address) {
                0x800F6314 => 0x800FB780,
                0x800F6318 => 0x800FB7C0,
                0x800F6330 => 0x800FB7D8,
                0x800F896C => 0x800FDDD8,
                0x800F8B2C => 0x800FDFA0,
                0x800F8BEC => 0x800FE06C,
                0x800F8CB4 => 0x800FE12C,
                0x800F8D44 => 0x800FE1C4,
                0x800F8F70 => 0x800FE3D0,
                0x800F9024 => 0x800FE498,
                0x800F90D4 => 0x800FE54C,
                else => if (reference_address >= 0x80110000) reference_address + 0x569C else reference_address + self.battle_code_shift,
            };
        }
        return reference_address + self.battle_code_shift;
    }

    pub fn fieldEarlyCode(self: MainLayout, reference_address: u32) u32 {
        return @intCast(@as(i64, reference_address) + self.field_early_code_shift);
    }

    pub fn fieldCode(self: MainLayout, reference_address: u32) u32 {
        if (self.id == .japan_1_1) {
            return switch (reference_address) {
                0x80134000...0x8013B000 => reference_address + 0x5E9C,
                0x8013B001...0x8013E000 => reference_address + 0x5CC0,
                else => reference_address + 0x5C8C,
            };
        }
        if (self.id == .japan_original) {
            return switch (reference_address) {
                0x80134000...0x80139500 => reference_address + 0x496C,
                0x80139501...0x8013B000 => reference_address + 0x4978,
                0x8013B001...0x8013E000 => reference_address + 0x47F0,
                else => reference_address + 0x478C,
            };
        }
        return @intCast(@as(i64, reference_address) + self.field_code_shift);
    }

    pub fn lateCode(self: MainLayout, reference_address: u32) u32 {
        if (self.id == .japan_1_1 and reference_address < 0x80148000) {
            return reference_address + 0x6024;
        }
        return @intCast(@as(i64, reference_address) + self.late_code_shift);
    }

    pub fn forRelease(id: Id) !MainLayout {
        return switch (id) {
            .north_america_1_1 => reference,
            .asia => .{ .id = .asia },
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
                .war_return_state_slot = 0x8017DB58,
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
                .war_return_state_slot = 0x80181B18,
            },
            .japan_1_1 => .{
                .id = .japan_1_1,
                .early_table_shift = 0,
                .field_table_shift = 0x12C,
                .data_shift = 0x25F8,
                .late_data_shift = 0x18A0,
                .sine_table_shift = 0x17C8,
                .sound_code_shift = 0x34,
                .sound_loader_shift = 0x33D0,
                .refill_code_shift = 0x361C,
                .shop_code_shift = 0x5130,
                .mid_battle_code_shift = 0x5850,
                .battle_code_shift = 0x5ED0,
                .field_early_code_shift = 0x5E7C,
                .field_code_shift = 0x5E9C,
                .late_code_shift = 0x294C,
                .gameover_request_offset = 0x1458,
                .gameover_dispatch_lo = 0x830C,
                .spu_pitch_table = 0x80179BEC,
                .sin_cos_table = 0x80173D84,
                .bss_shift = 0x1760,
                .battle_context_pointer = 0x8017D61C,
                .war_return_state_slot = 0x8017F284,
            },
            .japan_original => .{
                .id = .japan_original,
                .early_table_shift = 0,
                .field_table_shift = 0xC,
                .data_shift = 0x25F8 + 0x34FC,
                .late_data_shift = 0x18A0 + 0x34B8,
                .sine_table_shift = 0x17C8 + 0x35BC,
                .sound_code_shift = 0x34,
                .sound_loader_shift = 0x32DC,
                .refill_code_shift = 0x361C,
                .shop_code_shift = 0x4AEC,
                .mid_battle_code_shift = 0x5850,
                .battle_code_shift = 0x5498,
                .field_early_code_shift = 0x4C5C,
                .field_code_shift = 0x496C,
                .late_code_shift = 0x294C,
                .gameover_request_offset = 0x142C,
                .gameover_dispatch_lo = 0x82B0,
                .spu_pitch_table = 0x8017C074,
                .sin_cos_table = 0x80177340,
                .bss_shift = 0x3BC0,
                .battle_context_pointer = 0x801819D0,
                .war_return_state_slot = 0x80181DE8,
            },
        };
    }
};

pub const vb6_path = "DATA/02_AREA.B/VB6.BIN";
pub const FilePin = struct { size: usize, sha256: *const [64]u8 };

pub fn vb6Pin(id: Id) FilePin {
    if (!@inComptime()) {
        if (text.active_pal_translation) |tr| switch (tr) {
            .german => if (id == .europe) return .{ .size = 458655, .sha256 = "aabaca935dd3f713a9c643a7a36b39775e4e61ad27e49f884d5158d8f3403130" },
            .spanish => if (id == .europe) return .{ .size = 458655, .sha256 = "831b2c9a8b385c3f553fad1aa84684f2155fe7c57d09688917d4e7ebe3976afa" },
            .french => if (id == .europe) return .{ .size = 458655, .sha256 = "ce34c1398e861c28822db3d38fe20719a6d4bc1ad9c13dc7a5b38de9b8e8e9c7" },
            .italian => if (id == .north_america_1_1) return .{ .size = 458655, .sha256 = "d85649d13626473836339fd1287301da5c408c544566b2ed7ff0d81f4d05ff10" },
            .indonesian => if (id == .north_america_1_0) return .{ .size = 458503, .sha256 = "4ac17d485a625c72d5675e6512a6c50b97baefde563273344dfd3792789662ab" },
        };
    }
    return switch (id) {
        .north_america_1_1, .europe, .asia => .{ .size = 458655, .sha256 = "3f67b5fe69b6fd591a1e7ebab5934cf7ceab6b7f5bdb1f090146b51ce3fc1f6a" },
        .north_america_1_0 => .{ .size = 458503, .sha256 = "c08bcd6a016f83c77d46b86fe05d28056bd72ed077031cda5ce9bd2b6b59137e" },
        .japan_original => .{ .size = 455935, .sha256 = "c046ecb485b17ba38f7f32a61e7ec6551cd9a6d932bd89de606f963cae15c741" },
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

// Whole logical ISO files, including their PS-X EXE headers. LBA and image
// container do not participate in the executable fingerprints.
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
        .id = .asia,
        .boot_path = "SCPS_451.84",
        .boot_sha256 = "fef4325494dc679ed2ebb630aff517ff81fcb70d12c52c55c76f895f2f096ced",
        .main_sha256 = "4d4b84307e1f3b2fe30471bac4d9985ce843fa73e5d81a72d53dea9b8ebb082a",
    },
    .{
        .id = .japan_original,
        .boot_path = "SLPS_000.97",
        .boot_sha256 = "5a3014257fa98f93a78c77d4ebe85f8af335f3029ea672e45570edbc46d8303d",
        .main_sha256 = "fb341fcf488fc00e4e49681905b4a33be7e9f8403c39e251fc6f95fc615c46bc",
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
    return (try identifyRetail(io, allocator, image, entries)).requireAdapter();
}

pub fn identifyRetail(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !*const Profile {
    if (image.allow_patched) {
        const pair = try probe(io, allocator, image, entries);
        defer allocator.free(pair.boot.file);
        defer allocator.free(pair.main.file);
        try text.activateForExecutables(&pair.boot.file_sha256, &pair.main.file_sha256, pair.main.body, catalog.main_base);
        return pair.layout(image);
    }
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

    pub fn layout(self: Probe, image: *disc.Image) !*const Profile {
        if (self.known()) |retail| return retail;
        if (!image.allow_patched) return recognize(image, self.boot_path, self.boot.file_sha256, self.main.file_sha256);
        if (image.observed_profile) |*cached| return cached;
        const allow_pallizzato_italian = std.mem.eql(u8, self.boot_path, "SLES_005.27") and
            std.mem.eql(u8, &self.boot.file_sha256, "45fd57e2441b1ef32ac260ca0bdda3b87bf30c1098e4f707cb5e2f6850c81488") and
            std.mem.eql(u8, &self.main.file_sha256, "b9e7ca2dc9361a5252293935f9f44a80febdebef2f2f6113a3114e2af00537d2");
        const id = try patchedLayout(if (allow_pallizzato_italian) "SLUS_002.92" else self.boot_path, self.boot.body, self.main.body);
        image.observed_boot = self.boot.file_sha256;
        image.observed_main = self.main.file_sha256;
        image.observed_profile = .{ .id = id, .boot_path = self.boot_path, .boot_sha256 = &image.observed_boot, .main_sha256 = &image.observed_main };
        return &image.observed_profile.?;
    }
};

/// Existing English producers consume linked tables at edition-specific addresses.
fn patchedLayout(path: []const u8, boot: []const u8, main: []const u8) !Id {
    const mips = @import("mips_reference.zig");
    const seed = try @import("new_game_seed.zig").locate(boot, catalog.slus_base);
    const items = try mips.findAddress(main, 21, &.{ 0x18400030, 0x00008021 }, &.{ 0x8E62001C, 0x00109080, 0x00521021 });
    const rooms = try mips.findAddress(main, 1, &.{0x00031880}, &.{ 0x00230821, 0x8C230000, 0x00021080 });
    for ([_]Id{ .north_america_1_0, .europe, .north_america_1_1 }) |id| {
        if (!std.mem.eql(u8, path, profileFor(id).boot_path)) continue;
        const party = try PartyLayout.forRelease(id);
        const room = try RoomLayout.forRelease(id);
        const expected_seed: usize = switch (id) {
            .north_america_1_0 => 222304,
            .europe => 210584,
            .north_america_1_1 => 208864,
            else => unreachable,
        };
        if (seed.data_offset == expected_seed and items.address == party.table(0x80167658) and
            rooms.offset + 4 + catalog.main_base == room.loader_pair and rooms.address == room.mode1_table + 0x2C8)
            return id;
    }
    return error.UnqualifiedPatchedLayout;
}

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
    const profile = try pair.layout(image);
    try text.activateForExecutables(&pair.boot.file_sha256, &pair.main.file_sha256, pair.main.body, catalog.main_base);
    return .{ .profile = try profile.requireAdapter(), .boot = pair.boot, .main = pair.main };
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

test "all six retail PS1 release layouts are qualified" {
    for (profiles) |p| {
        try std.testing.expectEqual(p.id, (try p.requireAdapter()).id);
        _ = try PartyLayout.forRelease(p.id);
        _ = try RoomLayout.forRelease(p.id);
        _ = try MainLayout.forRelease(p.id);
    }
}

test "patched layouts require corroborating boot, party and room consumers" {
    const a = std.testing.allocator;
    const boot = try a.alloc(u8, 222304 + @import("new_game_seed.zig").size);
    defer a.free(boot);
    @memset(boot, 0);
    const main = try a.alloc(u8, 0x80000);
    defer a.free(main);
    @memset(main, 0);
    const write = struct {
        fn words(buf: []u8, offset: usize, data: []const u32) void {
            for (data, 0..) |word, i| std.mem.writeInt(u32, buf[offset + i * 4 ..][0..4], word, .little);
        }
    }.words;
    const room = try RoomLayout.forRelease(.europe);
    const party = try PartyLayout.forRelease(.europe);
    const room_addr = room.mode1_table + 0x2C8;
    const item_addr = party.table(0x80167658);
    write(boot, 0, &.{ 0x3C07801B, 0x3C068004, 0x24c63698, 0x30C20003, 0x10400017, 0x34E78000, 0x24C81D60, 0x88C20003 });
    write(main, 0, &.{ 0x18400030, 0x00008021, 0x3c150000 | ((item_addr + 0x8000) >> 16), 0x26b50000 | (item_addr & 0xffff), 0x8E62001C, 0x00109080, 0x00521021 });
    const where = room.loader_pair - catalog.main_base - 4;
    write(main, where, &.{ 0x00031880, 0x3c010000 | ((room_addr + 0x8000) >> 16), 0x24210000 | (room_addr & 0xffff), 0x00230821, 0x8C230000, 0x00021080 });
    try std.testing.expectEqual(Id.europe, try patchedLayout("SLES_005.27", boot, main));
    try std.testing.expectError(error.UnqualifiedPatchedLayout, patchedLayout("SLUS_002.92", boot, main));
    write(boot, 8, &.{0x24c66460}); // NA 1.0 seed paired with the European MAIN.
    try std.testing.expectError(error.UnqualifiedPatchedLayout, patchedLayout("SLES_005.27", boot, main));
    write(main, where, &.{0});
    try std.testing.expectError(error.AddressReferenceMissing, patchedLayout("SLES_005.27", boot, main));
}
