//! Native battle SFX compiler -- the Zig counterpart of
//! `kit/tools/export_battle_sfx.py`.
//!
//! Reads MAIN.EXE's sound descriptor tables (`0x801651BC` for `0x05xx`
//! ordinary cues, `0x8016546C` for `0x08xx` timed cues) and bank table
//! (`0x80164834`), verifies dispatcher/consumer code pins and bank
//! independence across the five common slot-0 banks (`0x21..0x24, 0x4D`)
//! plus the optional Dwarves Trail and Vault slot-2 banks,
//! renders dry 44.1 kHz stereo 16-bit PCM via `spu.Voice`, and emits
//! byte-exact `battle_sfx.json` (`suikoden-battle-sfx/{1,2,3,5,6}`).

const std = @import("std");
const iso = @import("catalog.zig");
const audio = @import("audio.zig");
const ir = @import("battle_actor_ir.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");
const sound_context = @import("sound_context.zig");
const spu = @import("spu.zig");
const vab = @import("vab.zig");
const zon = @import("zon_fmt.zig");
const readAudioFixture = @import("audio_fixture_test.zig").read;

pub const bank_requests = [_]u16{ 0x21, 0x22, 0x23, 0x24, 0x4d };
pub const sound_table_va: u32 = 0x801651bc;
pub const timed_table_va: u32 = 0x8016546c;
pub const bank_table_va: u32 = 0x80164834;
pub const timed_requests = [_]u16{ 0x819, 0x81b, 0x81e, 0x81f };
pub const dwarf_trail_wings: u16 = 0x572;
pub const vault_boar_attack: u16 = 0x1000;
pub const dice_landing: u16 = 0x5a1;
pub const sample_rate: u32 = 44100;

const dwarf_trail_bank_request: u16 = 0x37;
const dwarf_vault_bank_request: u16 = 0x38;
const dice_landing_bank_request: u16 = 0x4b;
const founding_timed_request: u16 = 0x813;

const dwarf_trail_first_cue: u16 = 0x570;
const dwarf_trail_cue_count = 3;

const dispatcher_pins = [11]struct { addr: u32, word: u32 }{
    .{ .addr = 0x800c583c, .word = 0x2482fb00 },
    .{ .addr = 0x800c589c, .word = 0x94220000 },
    .{ .addr = 0x800c58b8, .word = 0x90220000 },
    .{ .addr = 0x800c58d8, .word = 0x90220000 },
    .{ .addr = 0x800c58e0, .word = 0x94639c12 },
    .{ .addr = 0x800c5464, .word = 0x34020037 },
    .{ .addr = 0x800c54d0, .word = 0x34020041 },
    .{ .addr = 0x800c5968, .word = 0x0c057c4d },
    .{ .addr = 0x800c5988, .word = 0x0c056c6e },
    .{ .addr = 0x801577b0, .word = 0xa032c148 },
    .{ .addr = 0x80154f1c, .word = 0x9084c148 },
};

const timed_pins = [12]struct { addr: u32, word: u32 }{
    .{ .addr = 0x800c5b98, .word = 0x144000a1 },
    .{ .addr = 0x800c5d04, .word = 0x34021000 },
    .{ .addr = 0x800c5e44, .word = 0x2c420003 },
    .{ .addr = 0x800c0d88, .word = 0x800c9090 },
    .{ .addr = 0x800c8fa4, .word = 0x0043102b },
    .{ .addr = 0x800c8fbc, .word = 0xa0220000 },
    .{ .addr = 0x800c9028, .word = 0x3c018018 },
    .{ .addr = 0x800c9024, .word = 0x34020010 },
    .{ .addr = 0x800c90c0, .word = 0x00621821 },
    .{ .addr = 0x800c92bc, .word = 0x2463fe00 },
    .{ .addr = 0x800c92dc, .word = 0x28630002 },
    .{ .addr = 0x800c9330, .word = 0xa0200000 },
};

/// Exact Trick unite sweep wave heights (`unite_trick_controller.py`:
/// `[-(abs(effect_sine(i * 128)) * 30 // 4096) for i in range(50)]`).
const trick_wave_heights = [50]i64{
    0,   -5,  -11, -16, -21, -24, -27, -29, -30, -29,
    -27, -24, -21, -16, -11, -5,  0,   -5,  -11, -16,
    -21, -24, -27, -29, -30, -29, -27, -24, -21, -16,
    -11, -5,  0,   -5,  -11, -16, -21, -24, -27, -29,
    -30, -29, -27, -24, -21, -16, -11, -5,  0,   -5,
};

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    InvalidBankRequest,
    BankSlotMismatch,
    EmptyToneSample,
    CommonBankInventoryChanged,
    CommonBankSlotChanged,
    CatalogInvalid,
    CatalogRowMissing,
    CatalogRowAmbiguous,
    DwarfTrailContextChanged,
    DwarfTrailVikiContextChanged,
    DwarfTrailCueChanged,
    DwarfTrailBankMismatch,
    DwarfTrailSampleChanged,
    DwarfTrailDecoderMismatch,
    FoundingTimedDescriptorChanged,
    EmptySourceBanks,
    ToneNotFound,
    ZeroSoundPitch,
    SoundTooLong,
    TimedDurationOutOfRange,
    DispatcherChanged,
    TimedConsumerChanged,
    InvalidActorsJson,
    InvalidSoundRequest,
    TrickWaveBindingDiffers,
    OutOfMemory,
};

pub const LoadedBank = struct {
    request: u16,
    va_lba: u32,
    va_size: u32,
    vb_lba: u32,
    vb_size: u32,
    va_sha256: [64]u8,
    vb_sha256: [64]u8,
    va_file: ?[]const u8 = null,
    vb_file: ?[]const u8 = null,
    parsed: vab.ParsedVab,
    /// Backing VB buffer borrowed by `parsed.raw_vags` when loaded from disc.
    vb_buf: []const u8 = &.{},
    owns_file_paths: bool = false,

    pub fn deinit(self: *LoadedBank, allocator: std.mem.Allocator) void {
        self.parsed.deinit(allocator);
        if (self.vb_buf.len > 0) allocator.free(self.vb_buf);
        if (self.owns_file_paths) {
            if (self.va_file) |p| allocator.free(p);
            if (self.vb_file) |p| allocator.free(p);
        }
    }
};

pub const CueEntry = struct {
    id: u16,
    bank: u8,
    program: u8,
    note: u8,
    tone_index: ?u8 = null,
    table_level: u8,
    duration_updates: ?u16 = null,
    sample: usize,
    pitch: u16,
    reverb: bool,
    retrigger: bool,
    sample_sha256: [64]u8,
    occupied_updates: ?u16 = null,
    pitch_delta: ?u16 = null,
    restore_stream: bool = false,
    // Filled after WAV render:
    path: []const u8 = "",
    frames: u32 = 0,
    sha256: [64]u8 = @splat(0),
};

pub const ResolveResult = union(enum) {
    ok: CueEntry,
    unsupported: []const u8,
};

pub const WavFile = struct {
    relative_path: []const u8,
    bytes: []const u8,
};

pub const UnsupportedCue = struct {
    id: u16,
    reason: []const u8,
};

pub const ExportOutput = struct {
    manifest: []const u8,
    wavs: []WavFile,
    schema: []const u8,
    cues: []CueEntry,
    unsupported: []UnsupportedCue,

    pub fn deinit(self: *ExportOutput, allocator: std.mem.Allocator) void {
        allocator.free(self.manifest);
        for (self.wavs) |w| allocator.free(w.bytes);
        allocator.free(self.wavs);
        for (self.cues) |cue| {
            if (cue.path.len > 0) allocator.free(cue.path);
        }
        allocator.free(self.cues);
        allocator.free(self.unsupported);
    }
};

fn slotTwoBank(request: u16) ?u16 {
    return switch (request) {
        0x59a...0x59c, 0x5a0 => 0x48,
        dwarf_trail_first_cue...dwarf_trail_wings => dwarf_trail_bank_request,
        vault_boar_attack => dwarf_vault_bank_request,
        dice_landing => dice_landing_bank_request,
        else => null,
    };
}

fn isTimedRequest(request: u16) bool {
    if (request == founding_timed_request) return true;
    for (timed_requests) |r| {
        if (r == request) return true;
    }
    return false;
}

fn mslice(body: []const u8, va: u32, size: usize) ![]const u8 {
    if (va < items.main_base) return error.PointerOutsideSource;
    const offset: usize = @intCast(va - items.main_base);
    if (offset > body.len or size > body.len - offset) return error.SourceShort;
    return body[offset .. offset + size];
}

fn mword(body: []const u8, va: u32) !u32 {
    const bytes = try mslice(body, va, 4);
    return std.mem.readInt(u32, bytes[0..4], .little);
}

fn bankRowOffset(main_body: []const u8, request: u16, layout: ps1.MainLayout) !usize {
    if (request < 0x21 or request >= 0x50) return error.InvalidBankRequest;
    const offset: usize = @as(usize, layout.data(bank_table_va) - items.main_base) + 32 * @as(usize, request - 0x21);
    if (offset + 32 > main_body.len) return error.SourceShort;
    return offset;
}

/// `export_battle_sfx.load_bank`: extract and parse a single VAB sound bank
/// from MAIN.EXE's bank descriptor table (`0x80164834`, requests `0x21..0x4F`).
pub const BankOptions = struct {
    allow_empty: bool = false,
    vb_body_size: ?u32 = null,
};

pub fn loadBank(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    request: u16,
    options: BankOptions,
) !LoadedBank {
    return loadBankForLayout(io, allocator, image, main_body, .reference, request, options);
}

pub fn loadBankForLayout(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    layout: ps1.MainLayout,
    request: u16,
    options: BankOptions,
) !LoadedBank {
    const row = try bankRowOffset(main_body, request, layout);
    if (main_body[row + 1] != main_body[row + 17]) return error.BankSlotMismatch;

    const va_size = std.mem.readInt(u32, main_body[row + 8 ..][0..4], .little);
    const va_lba = std.mem.readInt(u32, main_body[row + 12 ..][0..4], .little);
    const vb_read_size = std.mem.readInt(u32, main_body[row + 24 ..][0..4], .little);
    const vb_size = options.vb_body_size orelse vb_read_size;
    if (vb_size == 0 or vb_size > vb_read_size) return error.SourceShort;
    const vb_lba = std.mem.readInt(u32, main_body[row + 28 ..][0..4], .little);

    const va = try image.extract(io, allocator, va_lba, va_size);
    defer allocator.free(va);
    const vb = try image.extract(io, allocator, vb_lba, vb_size);
    errdefer allocator.free(vb);

    var parsed = try vab.parseVab(allocator, va, vb, .{ .allow_empty = options.allow_empty });
    errdefer parsed.deinit(allocator);

    for (parsed.programs) |tones| {
        for (tones) |tone| {
            if (parsed.raw_vags[tone.vag].len == 0) return error.EmptyToneSample;
        }
    }

    return .{
        .request = request,
        .va_lba = va_lba,
        .va_size = va_size,
        .vb_lba = vb_lba,
        .vb_size = vb_size,
        .va_sha256 = identity.sha256Hex(va),
        .vb_sha256 = identity.sha256Hex(vb),
        .parsed = parsed,
        .vb_buf = vb,
    };
}

/// `export_battle_sfx.banks`: validate the slot-0 bank inventory in MAIN.EXE
/// and load all five common sound banks (`0x21, 0x22, 0x23, 0x24, 0x4d`).
pub fn commonBanks(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
) ![bank_requests.len]LoadedBank {
    return commonBanksForLayout(io, allocator, image, main_body, .reference);
}

pub fn commonBanksForLayout(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    layout: ps1.MainLayout,
) ![bank_requests.len]LoadedBank {
    var matched_count: usize = 0;
    var req: u16 = 0x21;
    while (req < 0x50) : (req += 1) {
        const row = try bankRowOffset(main_body, req, layout);
        if (main_body[row + 1] == 0) {
            if (matched_count >= bank_requests.len or bank_requests[matched_count] != req) {
                return error.CommonBankInventoryChanged;
            }
            matched_count += 1;
        }
    }
    if (matched_count != bank_requests.len) return error.CommonBankInventoryChanged;

    var result: [bank_requests.len]LoadedBank = undefined;
    var loaded: usize = 0;
    errdefer {
        for (result[0..loaded]) |*b| b.deinit(allocator);
    }
    for (bank_requests, 0..) |request, i| {
        const row = try bankRowOffset(main_body, request, layout);
        if (main_body[row + 1] != 0 or main_body[row + 17] != 0) {
            return error.CommonBankSlotChanged;
        }
        result[i] = try loadBankForLayout(io, allocator, image, main_body, layout, request, .{});
        loaded += 1;
    }
    return result;
}

const CatalogFileSource = struct {
    file: []const u8,
    lba: u32,
    size: u32,
    sha256: [64]u8,
    bytes: []u8,
};

fn extractCatalogSuffix(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    entries: []const iso.CatalogEntry,
    suffix: []const u8,
) !CatalogFileSource {
    const row = try iso.findFileBySuffix(entries, suffix);
    const lba = std.math.cast(u32, row.lba) orelse return error.CatalogInvalid;
    const size = std.math.cast(u32, row.size) orelse return error.CatalogInvalid;
    const bytes = try image.extract(io, allocator, lba, size);
    return .{
        .file = row.path,
        .lba = lba,
        .size = size,
        .sha256 = identity.sha256Hex(bytes),
        .bytes = bytes,
    };
}

/// `export_battle_sfx.dwarf_trail_bank`: qualify and load the Dwarves Trail
/// slot-2 bank (`0x37` / `C01.VA` + `C01.VB`) for Death Boar and Eagle Man.
pub fn dwarfTrailBank(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    entries: []const iso.CatalogEntry,
) !LoadedBank {
    return dwarfTrailBankForLayout(io, allocator, image, main_body, .reference, entries);
}

pub fn dwarfTrailBankForLayout(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    layout: ps1.MainLayout,
    entries: []const iso.CatalogEntry,
) !LoadedBank {
    const vc1 = try extractCatalogSuffix(io, allocator, image, entries, "/VC1.BIN");
    defer allocator.free(vc1.bytes);
    const va = try extractCatalogSuffix(io, allocator, image, entries, "/C01.VA");
    defer allocator.free(va.bytes);
    const vb = try extractCatalogSuffix(io, allocator, image, entries, "/C01.VB");
    defer allocator.free(vb.bytes);

    const ctx = try sound_context.buildForLayout(allocator, main_body, layout);
    defer ctx.deinit(allocator);
    if (ctx.regions.len <= 2) return error.DwarfTrailContextChanged;
    const region = ctx.regions[2];
    const file_table = try mword(main_body, layout.data(0x8016f67c) + 2 * 4);
    const vc1_entry = layout.data(0x8016449c);

    const expected_entrances = [2]struct { point: usize, command: i16 }{
        .{ .point = 0, .command = 0x37 },
        .{ .point = 7, .command = 0x37 },
    };
    var entrance_count: usize = 0;
    for (region.points) |pt| {
        const entry_ptr = try mword(main_body, file_table + @as(u32, @intCast(pt.point)) * 4);
        if (entry_ptr == vc1_entry) {
            if (entrance_count >= expected_entrances.len or
                pt.point != expected_entrances[entrance_count].point or
                pt.cmd.command != expected_entrances[entrance_count].command)
            {
                return error.DwarfTrailContextChanged;
            }
            entrance_count += 1;
        }
    }
    if (entrance_count != expected_entrances.len or
        try mword(main_body, vc1_entry) != vc1.size or
        try mword(main_body, vc1_entry + 4) != vc1.lba)
    {
        return error.DwarfTrailContextChanged;
    }

    const teleport = try extractCatalogSuffix(io, allocator, image, entries, "/VB5CG.BIN");
    defer allocator.free(teleport.bytes);
    const viki_off: usize = switch (layout.id) {
        .japan_1_1 => 462920,
        .japan_original => 463520,
        else => 474108 + 6 * 4,
    };
    if (teleport.bytes.len < viki_off + 4 or
        !std.mem.eql(u8, teleport.bytes[viki_off .. viki_off + 4], &[_]u8{ 39, 64, 2, 0 }))
    {
        return error.DwarfTrailVikiContextChanged;
    }

    var bank = try loadBankForLayout(io, allocator, image, main_body, layout, dwarf_trail_bank_request, .{ .allow_empty = true });
    errdefer bank.deinit(allocator);

    if (bank.va_lba != va.lba or bank.va_size != va.size or !std.mem.eql(u8, &bank.va_sha256, &va.sha256) or
        bank.vb_lba != vb.lba or bank.vb_size != vb.size or !std.mem.eql(u8, &bank.vb_sha256, &vb.sha256))
    {
        return error.DwarfTrailBankMismatch;
    }

    bank.va_file = try allocator.dupe(u8, va.file);
    bank.owns_file_paths = true;
    bank.vb_file = try allocator.dupe(u8, vb.file);

    for (0..dwarf_trail_cue_count) |index| {
        const cue_id = dwarf_trail_first_cue + @as(u16, @intCast(index));
        const cue = switch (try resolveForLayout(main_body, layout, cue_id, &.{bank}, 2, false)) {
            .ok => |resolved| resolved,
            .unsupported => return error.DwarfTrailCueChanged,
        };
        if (cue.program != 0 or cue.note != 24 + index or cue.table_level != 20 or cue.sample != index) {
            return error.DwarfTrailSampleChanged;
        }
        const sample = bank.parsed.raw_vags[index];
        const independent = try audio.decodeAdpcm(allocator, sample[0..audio.adpcmEndOffset(sample)]);
        defer allocator.free(independent);
        if (!std.mem.eql(i16, independent, bank.parsed.samples[index])) {
            return error.DwarfTrailDecoderMismatch;
        }
    }

    return bank;
}

fn dwarfVaultBankForLayout(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    main_body: []const u8,
    layout: ps1.MainLayout,
    entries: []const iso.CatalogEntry,
) !LoadedBank {
    const vc3 = try extractCatalogSuffix(io, allocator, image, entries, "/VC3.BIN");
    defer allocator.free(vc3.bytes);
    const vc3_entry = layout.data(0x801644ac);
    if (try mword(main_body, vc3_entry) != vc3.size or try mword(main_body, vc3_entry + 4) != vc3.lba)
        return error.VaultSoundContextChanged;

    const va = try extractCatalogSuffix(io, allocator, image, entries, "/C02.VA");
    defer allocator.free(va.bytes);
    const vb = try extractCatalogSuffix(io, allocator, image, entries, "/C02.VB");
    defer allocator.free(vb.bytes);
    var bank = try loadBankForLayout(io, allocator, image, main_body, layout, dwarf_vault_bank_request, .{ .vb_body_size = vb.size });
    errdefer bank.deinit(allocator);
    if (bank.va_lba != va.lba or bank.va_size != va.size or !std.mem.eql(u8, &bank.va_sha256, &va.sha256) or
        bank.vb_lba != vb.lba or bank.vb_size != 26720 or !std.mem.eql(u8, &bank.vb_sha256, &vb.sha256))
        return error.VaultSoundContextChanged;

    const tones = bank.parsed.programs[0];
    const cue = switch (try resolveForLayout(main_body, layout, vault_boar_attack, &.{bank}, 2, false)) {
        .ok => |resolved| resolved,
        .unsupported => return error.VaultSoundContextChanged,
    };
    if (tones.len != 1 or tones[0].min != 24 or tones[0].max != 24 or cue.sample != 0)
        return error.VaultSoundContextChanged;
    const sample = bank.parsed.raw_vags[0];
    const independent = try audio.decodeAdpcm(allocator, sample[0..audio.adpcmEndOffset(sample)]);
    defer allocator.free(independent);
    if (!std.mem.eql(i16, independent, bank.parsed.samples[0])) return error.VaultSoundContextChanged;

    bank.va_file = try allocator.dupe(u8, va.file);
    bank.owns_file_paths = true;
    bank.vb_file = try allocator.dupe(u8, vb.file);
    return bank;
}

fn timedLevels(table_level: u8, tone: vab.ToneAttr) [2]i32 {
    return spu.voiceLevels(
        .{ tone.bank_vol, table_level, tone.program_vol, tone.vol },
        .{ tone.pan, tone.program_pan, 64 },
        true,
        .{ 127, 127 },
        true,
        false,
    );
}

/// `export_battle_sfx.resolve_timed`: qualify a `0x08xx` timed battle sound
/// request against MAIN.EXE (`0x8016546C`) and the supplied common banks.
pub fn resolveTimed(
    main_body: []const u8,
    request: u16,
    source_banks: []const LoadedBank,
) !ResolveResult {
    return resolveTimedForLayout(main_body, .reference, request, source_banks);
}

pub fn resolveTimedForLayout(
    main_body: []const u8,
    layout: ps1.MainLayout,
    request: u16,
    source_banks: []const LoadedBank,
) !ResolveResult {
    if (!isTimedRequest(request)) {
        return .{ .unsupported = "unqualified timed sound request" };
    }
    if (source_banks.len == 0) return error.EmptySourceBanks;

    const bytes = try mslice(main_body, layout.data(timed_table_va) + 12 * @as(u32, request - 0x800), 12);
    const bank = bytes[0];
    const program = bytes[1];
    const index = bytes[2];
    const note = bytes[3];
    const period = std.mem.readInt(u16, bytes[4..6], .little);
    const delta = std.mem.readInt(u16, bytes[6..8], .little);
    const duration = std.mem.readInt(u16, bytes[8..10], .little);
    const mode = bytes[10];
    const level = bytes[11];

    const expected_delta: u16 = if (request == founding_timed_request) 1 else 0;
    if (bank != 0 or period != 1 or delta != expected_delta or mode != 1 or
        duration == 0 or duration > 600 or level == 0 or level > 127)
    {
        return .{ .unsupported = "unqualified timed sound controller" };
    }

    if (request == founding_timed_request) {
        if (program != 2 or index != 3 or note != 40 or duration != 8 or level != 45) {
            return error.FoundingTimedDescriptorChanged;
        }
    }

    if (program >= 128 or index >= source_banks[0].parsed.programs[program].len) {
        return error.ToneNotFound;
    }
    const tone0 = source_banks[0].parsed.programs[program][index];
    for (source_banks[1..]) |data| {
        if (index >= data.parsed.programs[program].len) return error.ToneNotFound;
        if (!std.meta.eql(data.parsed.programs[program][index], tone0)) {
            return .{ .unsupported = "direct tone is bank-dependent" };
        }
    }

    const sample = tone0.vag;
    const raw0 = source_banks[0].parsed.raw_vags[sample];
    const loop0 = source_banks[0].parsed.loops[sample];
    for (source_banks[1..]) |data| {
        if (sample >= data.parsed.raw_vags.len or
            !std.mem.eql(u8, data.parsed.raw_vags[sample], raw0) or
            !std.meta.eql(data.parsed.loops[sample], loop0))
        {
            return .{ .unsupported = "sample is bank-dependent" };
        }
    }

    if (loop0.loop_repeats or source_banks[0].parsed.samples[sample].len == 0) {
        return .{ .unsupported = "looping or empty timed sample" };
    }

    const pitch = try spu.pitchRegisterAt(main_body, layout.spu_pitch_table, note, tone0.center, tone0.shift, null);
    const levels = timedLevels(level, tone0);
    const fade_updates: i32 = @max(@as(i32, 1), @divFloor(@max(@as(i32, 0), levels[0] - 1) + 511, 512));
    const occupied: u16 = @intCast(@as(i32, duration) + fade_updates - 1);

    return .{
        .ok = .{
            .id = request,
            .bank = bank,
            .program = program,
            .note = note,
            .tone_index = index,
            .table_level = level,
            .duration_updates = duration,
            .sample = sample,
            .pitch = pitch,
            .reverb = (tone0.mode & 4) != 0,
            .retrigger = false,
            .sample_sha256 = identity.sha256Hex(raw0),
            .occupied_updates = occupied,
            .pitch_delta = if (delta != 0) delta else null,
        },
    };
}

/// `export_battle_sfx.resolve`: qualify an ordinary `0x05xx` or timed `0x08xx`
/// battle sound request against MAIN.EXE and the supplied sound banks.
pub fn resolve(
    main_body: []const u8,
    request: u16,
    source_banks: []const LoadedBank,
    slot: u8,
    restore_stream: bool,
) !ResolveResult {
    return resolveForLayout(main_body, .reference, request, source_banks, slot, restore_stream);
}

pub fn resolveForLayout(
    main_body: []const u8,
    layout: ps1.MainLayout,
    request: u16,
    source_banks: []const LoadedBank,
    slot: u8,
    restore_stream: bool,
) !ResolveResult {
    if (restore_stream and request != 0x52a) {
        return .{ .unsupported = "unqualified stream restoration cue" };
    }
    if (slot != 0) {
        const expected_bank = slotTwoBank(request);
        if (slot != 2 or expected_bank == null or
            source_banks.len != 1 or source_banks[0].request != expected_bank.?)
        {
            return .{ .unsupported = "unqualified mode sound bank" };
        }
    }
    const source_request: u16 = if (request == vault_boar_attack) 0x570 else request;
    if ((source_request >> 8) == 8) {
        return resolveTimedForLayout(main_body, layout, request, source_banks);
    }
    if ((source_request >> 8) != 5) {
        return .{ .unsupported = "different sound-command class" };
    }
    if ((request == 0x52a or request == 0x595) and !restore_stream) {
        return .{ .unsupported = "sound request also changes stream volume" };
    }
    if (source_banks.len == 0) return error.EmptySourceBanks;

    const bytes = try mslice(main_body, layout.data(sound_table_va) + 4 * @as(u32, source_request - 0x500), 4);
    const packed_val = std.mem.readInt(u16, bytes[0..2], .little);
    const note = bytes[2];
    const level = bytes[3];
    const bank: u8 = @intCast(packed_val >> 8);
    const program: u8 = @intCast(packed_val & 0xFF);

    if (bank != slot) {
        return .{ .unsupported = "sound bank slot differs from supplied banks" };
    }

    const wrapped_gain: u8 = @truncate(@as(u32, @intCast(@max(@as(i32, 20), @as(i32, level) + 55))));
    if (wrapped_gain > 127) {
        return .{ .unsupported = "source stereo level exceeds supported voice range" };
    }
    if (program >= 128) {
        return .{ .unsupported = "tone is missing, layered or bank-dependent" };
    }

    var tone0: ?vab.ToneAttr = null;
    for (source_banks, 0..) |data, bank_i| {
        var found: ?vab.ToneAttr = null;
        var count: usize = 0;
        for (data.parsed.programs[program]) |tone| {
            if (tone.min <= note and note <= tone.max) {
                found = tone;
                count += 1;
            }
        }
        if (count != 1) {
            return .{ .unsupported = "tone is missing, layered or bank-dependent" };
        }
        if (bank_i == 0) {
            tone0 = found;
        } else if (!std.meta.eql(found.?, tone0.?)) {
            return .{ .unsupported = "tone is missing, layered or bank-dependent" };
        }
    }

    const tone = tone0.?;
    const index = tone.vag;
    const raw0 = source_banks[0].parsed.raw_vags[index];
    const loop0 = source_banks[0].parsed.loops[index];
    for (source_banks[1..]) |data| {
        if (index >= data.parsed.raw_vags.len or
            !std.mem.eql(u8, data.parsed.raw_vags[index], raw0) or
            !std.meta.eql(data.parsed.loops[index], loop0))
        {
            return .{ .unsupported = "sample is bank-dependent" };
        }
    }

    if (loop0.loop_repeats or source_banks[0].parsed.samples[index].len == 0) {
        return .{ .unsupported = "looping or empty sample requires live voice control" };
    }

    const pitch = try spu.pitchRegisterAt(main_body, layout.spu_pitch_table, note, tone.center, tone.shift, null);
    const retrigger = switch (request) {
        0x520, 0x521, 0x532, 0x53a, 0x56a => false,
        else => true,
    };

    return .{
        .ok = .{
            .id = request,
            .bank = bank,
            .program = program,
            .note = note,
            .table_level = level,
            .sample = index,
            .pitch = pitch,
            .reverb = (tone.mode & 4) != 0,
            .retrigger = retrigger,
            .sample_sha256 = identity.sha256Hex(raw0),
            .restore_stream = restore_stream,
        },
    };
}

fn packMixedPcm(allocator: std.mem.Allocator, left: []const f64, right: []const f64) ![]u8 {
    const out = try allocator.alloc(u8, left.len * 4);
    errdefer allocator.free(out);
    for (left, right, 0..) |l, r, i| {
        const l_mixed = try spu.mixSample(@intFromFloat(l), 0, 0, spu.default_master_volume);
        const r_mixed = try spu.mixSample(@intFromFloat(r), 0, 0, spu.default_master_volume);
        std.mem.writeInt(i16, out[i * 4 ..][0..2], l_mixed, .little);
        std.mem.writeInt(i16, out[i * 4 + 2 ..][0..2], r_mixed, .little);
    }
    return out;
}

/// `export_battle_sfx.render` / `render_timed`: render one qualified cue to
/// dry 44.1 kHz stereo signed 16-bit little-endian PCM bytes.
pub fn renderPcm(
    allocator: std.mem.Allocator,
    entry: CueEntry,
    source_banks: []const LoadedBank,
) ![]u8 {
    if (source_banks.len == 0) return error.EmptySourceBanks;
    const data = &source_banks[0];

    if (entry.tone_index) |tone_idx| {
        const duration_updates = entry.duration_updates orelse return error.TimedDurationOutOfRange;
        const occupied_updates = entry.occupied_updates orelse return error.TimedDurationOutOfRange;
        const frames: usize = @as(usize, occupied_updates) * 735;
        if (frames == 0 or frames > 441000) return error.TimedDurationOutOfRange;
        if (entry.program >= 128 or tone_idx >= data.parsed.programs[entry.program].len) {
            return error.ToneNotFound;
        }
        const tone = data.parsed.programs[entry.program][tone_idx];
        const levels = timedLevels(entry.table_level, tone);
        const init_step = @as(f64, @floatFromInt(@min(entry.pitch, @as(u16, 0x3fff)))) / 4096.0;
        var voice = spu.Voice.init(
            data.parsed.samples[entry.sample],
            0,
            0,
            false,
            init_step,
            tone.adsr1,
            tone.adsr2,
        );
        voice.env.keyOn();

        const left = try allocator.alloc(f64, frames);
        defer allocator.free(left);
        const right = try allocator.alloc(f64, frames);
        defer allocator.free(right);
        @memset(left, 0.0);
        @memset(right, 0.0);

        const delta: u32 = entry.pitch_delta orelse 0;
        for (0..occupied_updates) |update| {
            if (update > 0) {
                // Mode 1 updates the retained Q12 pitch, initialized separately from the note.
                const raw_pitch: u32 = (4096 + @as(u32, @intCast(update)) * delta) & 65535;
                voice.step = @as(f64, @floatFromInt(@min(raw_pitch, @as(u32, 0x3fff)))) / 4096.0;
            }
            const reduction: i32 = @max(
                @as(i32, 0),
                @as(i32, @intCast(update)) - @as(i32, duration_updates) + 1,
            ) * 512;
            voice.vol_l = @as(f64, @floatFromInt(@max(@as(i32, 0), levels[0] - reduction))) / 16384.0;
            voice.vol_r = @as(f64, @floatFromInt(@max(@as(i32, 0), levels[1] - reduction))) / 16384.0;
            _ = voice.render(left, right, update * 735, 735);
        }
        return packMixedPcm(allocator, left, right);
    }

    if (entry.program >= 128) return error.ToneNotFound;
    var found_tone: ?vab.ToneAttr = null;
    for (data.parsed.programs[entry.program]) |t| {
        if (t.min <= entry.note and entry.note <= t.max) {
            found_tone = t;
            break;
        }
    }
    const tone = found_tone orelse return error.ToneNotFound;
    const sample = data.parsed.samples[entry.sample];
    const step = @as(f64, @floatFromInt(@min(entry.pitch, @as(u16, 0x3fff)))) / 4096.0;
    if (step <= 0.0) return error.ZeroSoundPitch;
    const frames: usize = @as(usize, @intFromFloat(@ceil(@as(f64, @floatFromInt(sample.len)) / step))) + 1;
    if (frames > @as(usize, sample_rate) * 10) return error.SoundTooLong;

    var voice = spu.Voice.init(sample, 0, 0, false, step, tone.adsr1, tone.adsr2);
    const left = try allocator.alloc(f64, frames);
    defer allocator.free(left);
    const right = try allocator.alloc(f64, frames);
    defer allocator.free(right);
    @memset(left, 0.0);
    @memset(right, 0.0);

    // SsUtKeyOn stores the requested level in an unsigned byte before voice setup.
    const gain: i32 = @intCast(@as(u8, @truncate(@as(u32, @intCast(@max(@as(i32, 20), @as(i32, entry.table_level) + 55))))));
    const levels = spu.voiceLevels(
        .{ tone.bank_vol, gain, tone.program_vol, tone.vol },
        .{ tone.pan, tone.program_pan, 64 },
        true,
        .{ 127, 127 },
        true,
        false,
    );
    voice.vol_l = @as(f64, @floatFromInt(levels[0])) / 16384.0;
    voice.vol_r = @as(f64, @floatFromInt(levels[1])) / 16384.0;
    voice.env.keyOn();

    const used = voice.render(left, right, 0, frames);
    return packMixedPcm(allocator, left[0..used], right[0..used]);
}

/// Render a qualified cue to WAV bytes and populate `entry.path`, `entry.frames`,
/// and `entry.sha256`.
pub fn renderCueWav(
    allocator: std.mem.Allocator,
    entry: *CueEntry,
    source_banks: []const LoadedBank,
) ![]u8 {
    const pcm = try renderPcm(allocator, entry.*, source_banks);
    defer allocator.free(pcm);

    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, sample_rate, pcm);
    const wav_bytes = try wav.toOwnedSlice(allocator);
    errdefer allocator.free(wav_bytes);

    entry.path = try std.fmt.allocPrint(allocator, "{x:0>4}.wav", .{entry.id});
    entry.frames = @intCast(pcm.len / 4);
    entry.sha256 = identity.sha256Hex(wav_bytes);
    return wav_bytes;
}

/// Validate MAIN.EXE's 11 battle sound dispatcher pins and (when `has_timed`
/// is true) the 12 timed sound consumer pins.
pub fn verifyDispatcherPins(main_body: []const u8, has_timed: bool) !void {
    return verifyDispatcherPinsForLayout(main_body, .reference, has_timed);
}

pub fn verifyDispatcherPinsForLayout(main_body: []const u8, layout: ps1.MainLayout, has_timed: bool) !void {
    if (layout.id == .north_america_1_1) {
        for (dispatcher_pins) |pin| {
            if (try mword(main_body, pin.addr) != pin.word) {
                return error.DispatcherChanged;
            }
        }
        if (has_timed) {
            for (timed_pins) |pin| {
                if (try mword(main_body, pin.addr) != pin.word) {
                    return error.TimedConsumerChanged;
                }
            }
        }
        return;
    }
    for (dispatcher_pins) |pin| {
        if (pin.addr >= 0x80100000 or pin.word >> 26 == 3 or pin.addr == 0x800c58e0) continue;
        const shift: u32 = if (layout.id == .japan_original) switch (pin.addr) {
            0x800c5464 => 0x32C8,
            0x800c54d0, 0x800c583c => 0x32C0,
            else => 0x32D0,
        } else if (layout.id == .japan_1_1)
            (if (pin.addr < 0x800c5600) @as(u32, 0x332C) else 0x331C)
        else
            layout.sound_code_shift;
        if (try mword(main_body, pin.addr + shift) != pin.word) {
            return error.DispatcherChanged;
        }
    }
    if (has_timed) {
        for (timed_pins) |pin| {
            if (layout.id == .japan_original) {
                if (pin.addr == 0x800c92dc) {
                    if (try mword(main_body, 0x800CC430) != 0x28420002) return error.TimedConsumerChanged;
                    continue;
                }
                const shift: u32 = switch (pin.addr) {
                    0x800c0d88, 0x800c5b98, 0x800c9024, 0x800c9028, 0x800c90c0 => continue,
                    0x800c5d04 => 0x32C0,
                    0x800c5e44 => 0x32AC,
                    0x800c8fa4, 0x800c8fbc => 0x3158,
                    0x800c92bc => 0x3160,
                    0x800c9330 => 0x315C,
                    else => 0x3158,
                };
                if (try mword(main_body, pin.addr + shift) != pin.word) {
                    return error.TimedConsumerChanged;
                }
                continue;
            }
            if (layout.id == .japan_1_1) {
                const shift: u32 = switch (pin.addr) {
                    0x800c0d88, 0x800c5b98, 0x800c9028, 0x800c90c0 => continue,
                    0x800c5d04 => 0x332C,
                    0x800c5e44 => 0x3334,
                    0x800c8fa4, 0x800c8fbc => 0x343C,
                    0x800c9024 => 0x3444,
                    else => 0x33C8,
                };
                if (try mword(main_body, pin.addr + shift) != pin.word) {
                    return error.TimedConsumerChanged;
                }
                continue;
            }
            if (pin.addr == 0x800c0d88) {
                if (try mword(main_body, pin.addr) != pin.word + layout.sound_loader_shift) {
                    return error.TimedConsumerChanged;
                }
                continue;
            }
            const shift: u32 = if (pin.addr < 0x800c6800) layout.sound_code_shift else layout.sound_loader_shift;
            if (try mword(main_body, pin.addr + shift) != pin.word) {
                return error.TimedConsumerChanged;
            }
        }
    }
}

pub const ZonCue = struct {
    id: u16,
    bank: u8,
    program: u8,
    note: u8,
    tone_index: ?u8 = null,
    table_level: u8,
    duration_updates: ?u16 = null,
    sample: usize,
    pitch: u16,
    reverb: bool,
    retrigger: bool,
    sample_sha256: []const u8,
    occupied_updates: ?u16 = null,
    pitch_delta: u16 = 0,
    restore_stream: bool = false,
    path: []const u8,
    frames: u32,
    sha256: []const u8,
};

pub const ZonSourceBank = struct {
    request: u16,
    va_lba: u32,
    va_size: u32,
    vb_lba: u32,
    vb_size: u32,
    va_sha256: []const u8,
    vb_sha256: []const u8,
    va_file: ?[]const u8 = null,
    vb_file: ?[]const u8 = null,
};

pub fn cueZon(allocator: std.mem.Allocator, cue: CueEntry) !ZonCue {
    return .{
        .id = cue.id,
        .bank = cue.bank,
        .program = cue.program,
        .note = cue.note,
        .tone_index = cue.tone_index,
        .table_level = cue.table_level,
        .duration_updates = cue.duration_updates,
        .sample = cue.sample,
        .pitch = cue.pitch,
        .reverb = cue.reverb,
        .retrigger = cue.retrigger,
        .sample_sha256 = try allocator.dupe(u8, &cue.sample_sha256),
        .occupied_updates = cue.occupied_updates,
        .pitch_delta = cue.pitch_delta orelse 0,
        .restore_stream = cue.restore_stream,
        .path = cue.path,
        .frames = cue.frames,
        .sha256 = try allocator.dupe(u8, &cue.sha256),
    };
}

pub fn sourceBankZon(allocator: std.mem.Allocator, bank: LoadedBank) !ZonSourceBank {
    return .{
        .request = bank.request,
        .va_lba = bank.va_lba,
        .va_size = bank.va_size,
        .vb_lba = bank.vb_lba,
        .vb_size = bank.vb_size,
        .va_sha256 = try allocator.dupe(u8, &bank.va_sha256),
        .vb_sha256 = try allocator.dupe(u8, &bank.vb_sha256),
        .va_file = bank.va_file,
        .vb_file = bank.vb_file,
    };
}

/// Compile a requested set of battle SFX cue IDs directly from the disc image
/// and tracked ISO catalog, producing WAV bytes and native `battle_sfx.zon`.
pub fn compileRequested(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    entries: []const iso.CatalogEntry,
    requested: []const u16,
) !ExportOutput {
    var scratch_arena = std.heap.ArenaAllocator.init(allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    // Sort and deduplicate requested IDs.
    const sorted = try scratch.dupe(u16, requested);
    std.mem.sort(u16, sorted, {}, std.sort.asc(u16));
    var unique_len: usize = 0;
    for (sorted) |id| {
        if (unique_len == 0 or sorted[unique_len - 1] != id) {
            sorted[unique_len] = id;
            unique_len += 1;
        }
    }
    const unique_ids = sorted[0..unique_len];

    var has_timed = false;
    var needs_trail = false;
    var needs_vault = false;
    for (unique_ids) |id| {
        if ((id >> 8) == 8) has_timed = true;
        if (slotTwoBank(id) == dwarf_trail_bank_request) needs_trail = true;
        if (id == vault_boar_attack) needs_vault = true;
    }

    const exe = try ps1.executables(io, scratch, image, entries);
    defer exe.deinit(scratch);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    const main_body = exe.main.body;
    try verifyDispatcherPinsForLayout(main_body, layout, has_timed);

    const source_banks = try commonBanksForLayout(io, scratch, image, main_body, layout);

    var trail_bank: ?LoadedBank = null;
    var vault_bank: ?LoadedBank = null;
    if (needs_trail or needs_vault) {
        if (needs_trail) trail_bank = try dwarfTrailBankForLayout(io, scratch, image, main_body, layout, entries);
        if (needs_vault) vault_bank = try dwarfVaultBankForLayout(io, scratch, image, main_body, layout, entries);
    }

    var cues_list: std.ArrayList(CueEntry) = .empty;
    errdefer {
        for (cues_list.items) |cue| {
            if (cue.path.len > 0) allocator.free(cue.path);
        }
        cues_list.deinit(allocator);
    }
    var wavs_list: std.ArrayList(WavFile) = .empty;
    errdefer {
        for (wavs_list.items) |w| allocator.free(w.bytes);
        wavs_list.deinit(allocator);
    }
    var unsupported_list: std.ArrayList(UnsupportedCue) = .empty;
    errdefer unsupported_list.deinit(allocator);

    for (unique_ids) |request| {
        const bank = slotTwoBank(request) orelse 0;
        const cue_banks: []const LoadedBank = switch (bank) {
            dwarf_trail_bank_request => (&trail_bank.?)[0..1],
            dwarf_vault_bank_request => (&vault_bank.?)[0..1],
            else => &source_banks,
        };
        const slot: u8 = if (bank == dwarf_trail_bank_request or bank == dwarf_vault_bank_request) 2 else 0;

        switch (try resolveForLayout(main_body, layout, request, cue_banks, slot, false)) {
            .unsupported => |reason| {
                try unsupported_list.append(allocator, .{ .id = request, .reason = reason });
            },
            .ok => |resolved_entry| {
                var entry = resolved_entry;
                const wav_bytes = try renderCueWav(allocator, &entry, cue_banks);
                errdefer {
                    allocator.free(wav_bytes);
                    if (entry.path.len > 0) allocator.free(entry.path);
                }
                try wavs_list.append(allocator, .{
                    .relative_path = entry.path,
                    .bytes = wav_bytes,
                });
                try cues_list.append(allocator, entry);
            },
        }
    }

    var has_founding = false;
    var has_timed_cue = false;
    for (cues_list.items) |cue| {
        if (cue.id == founding_timed_request) has_founding = true;
        if (cue.tone_index != null) has_timed_cue = true;
    }
    const schema: []const u8 = if (needs_vault)
        "suikoden-battle-sfx/6"
    else if (has_founding)
        "suikoden-battle-sfx/5"
    else if (trail_bank != null)
        "suikoden-battle-sfx/3"
    else if (has_timed_cue)
        "suikoden-battle-sfx/2"
    else
        "suikoden-battle-sfx/1";

    const zon_cues = try scratch.alloc(ZonCue, cues_list.items.len);
    for (cues_list.items, zon_cues) |cue, *dst| {
        dst.* = try cueZon(scratch, cue);
    }
    var zon_banks: std.ArrayList(ZonSourceBank) = .empty;
    for (source_banks) |b| try zon_banks.append(scratch, try sourceBankZon(scratch, b));
    if (trail_bank) |tb| try zon_banks.append(scratch, try sourceBankZon(scratch, tb));
    if (vault_bank) |vb| try zon_banks.append(scratch, try sourceBankZon(scratch, vb));

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = schema,
        .status = "candidate; dry; listening and promotion pending",
        .sample_rate = sample_rate,
        .cues = zon_cues,
        .unsupported = unsupported_list.items,
        .sources = zon_banks.items,
        .source_table = "MAIN.EXE 0x801651BC/0x8016546C; dispatchers 0x800C5830/0x800C5B5C",
        .source_level = "0x05xx stereo +55/mono +65, minimum 20 then unsigned-byte voice storage; 0x08xx direct table level without that offset",
    });

    return .{
        .manifest = manifest,
        .wavs = try wavs_list.toOwnedSlice(allocator),
        .schema = schema,
        .cues = try cues_list.toOwnedSlice(allocator),
        .unsupported = try unsupported_list.toOwnedSlice(allocator),
    };
}

fn addSoundId(set: *std.AutoHashMap(u16, void), raw: i64) !void {
    if (raw < 0 or raw > 65535) return error.InvalidSoundRequest;
    try set.put(@intCast(raw), {});
}

const ActorSound = struct { at: u32 = 0, id: u32 };

const ActorOrbit = struct { sounds: []const ActorSound = &.{} };

const ActorController = struct {
    mode: enum { beauty, owner_clock, orbit } = .beauty,
    orbit: ?ActorOrbit = null,
};

const ActorsUnite = struct {
    record: u32 = 0,
    controller: ?ActorController = null,
    wave_heights: ?[]const i32 = null,
};

const ActorsEffect = struct { sounds: []const ActorSound = &.{} };

const ActorsAreaWorker = struct { sounds: []const ActorSound = &.{} };

const ActorsAreaMagic = struct { worker: ?ActorsAreaWorker = null };

const ActorsPrograms = struct { programs: []const ir.Program = &.{} };

const ActorsPacket = struct {
    programs: ActorsPrograms = .{},
    enemy_magic: ?struct { effect: ?ActorsEffect = null } = null,
    enemy_area_magic: []const ActorsAreaMagic = &.{},
    unites: []const ActorsUnite = &.{},
};

/// `export_battle_sfx.cues`: extract sorted unique sound cue IDs from the
/// native battle actors ZON packet (`unites.zon`). Reads typed
/// `battle_actor_ir.Program` instructions, enemy magic/area-magic sound rows,
/// Unite orbit sounds, and the Trick Unite `wave_heights` table.
pub fn cuesFromActorsZon(allocator: std.mem.Allocator, actors_zon: []const u8) ![]u16 {
    var parse_arena_state = std.heap.ArenaAllocator.init(allocator);
    defer parse_arena_state.deinit();
    const parse_arena = parse_arena_state.allocator();
    const packet = zon.parseFromSliceLeaky(ActorsPacket, parse_arena, actors_zon, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidActorsZon,
    };

    var set = std.AutoHashMap(u16, void).init(allocator);
    defer set.deinit();

    for (packet.programs.programs) |program| {
        for (program.instructions) |instruction| switch (instruction) {
            .command => |command| switch (command) {
                .sound => |id| try addSoundId(&set, id),
                else => {},
            },
            else => {},
        };
    }

    if (packet.enemy_magic) |magic| if (magic.effect) |effect| {
        for (effect.sounds) |sound| try addSoundId(&set, sound.id);
    };

    for (packet.enemy_area_magic) |area| if (area.worker) |worker| {
        for (worker.sounds) |sound| try addSoundId(&set, sound.id);
    };

    for (packet.unites) |unite| {
        if (unite.controller) |controller| if (controller.orbit) |orbit| {
            for (orbit.sounds) |sound| try addSoundId(&set, sound.id);
        };
        if (unite.wave_heights) |heights| {
            if (unite.record != 14) return error.TrickWaveBindingDiffers;
            if (heights.len != trick_wave_heights.len) return error.TrickWaveBindingDiffers;
            for (heights, trick_wave_heights) |height, expected| {
                if (height != expected) return error.TrickWaveBindingDiffers;
            }
            try set.put(0x513, {});
            try set.put(0x81b, {});
        }
    }

    const result = try allocator.alloc(u16, set.count());
    var i: usize = 0;
    var it = set.keyIterator();
    while (it.next()) |key_ptr| {
        result[i] = key_ptr.*;
        i += 1;
    }
    std.mem.sort(u16, result, {}, std.sort.asc(u16));
    return result;
}

test "cuesFromActorsZon extracts sorted unique IDs from all actor sources" {
    const allocator = std.testing.allocator;
    const sample_zon =
        \\.{
        \\  .programs = .{ .programs = .{
        \\    .{ .id = "programs/test", .instructions = .{
        \\      .{ .command = .{ .sound = 1306 } },
        \\      .{ .delay = 4 },
        \\      .{ .command = .{ .sound = 1281 } },
        \\    } },
        \\  } },
        \\  .enemy_magic = .{ .effect = .{ .sounds = .{
        \\    .{ .at = 1, .id = 2073 },
        \\    .{ .at = 2, .id = 1281 },
        \\  } } },
        \\  .enemy_area_magic = .{
        \\    .{ .worker = .{ .sounds = .{.{ .at = 0, .id = 2067 }} } },
        \\  },
        \\  .unites = .{
        \\    .{
        \\      .record = 14,
        \\      .controller = .{ .mode = .orbit, .orbit = .{ .sounds = .{.{ .at = 1, .id = 1394 }} } },
        \\      .wave_heights = .{
        \\        0, -5, -11, -16, -21, -24, -27, -29, -30, -29,
        \\        -27, -24, -21, -16, -11, -5, 0, -5, -11, -16,
        \\        -21, -24, -27, -29, -30, -29, -27, -24, -21, -16,
        \\        -11, -5, 0, -5, -11, -16, -21, -24, -27, -29,
        \\        -30, -29, -27, -24, -21, -16, -11, -5, 0, -5,
        \\      },
        \\    },
        \\  },
        \\}
    ;
    const ids = try cuesFromActorsZon(allocator, sample_zon);
    defer allocator.free(ids);
    try std.testing.expectEqualSlices(u16, &[_]u16{ 0x501, 0x513, 0x51a, 0x572, 0x813, 0x819, 0x81b }, ids);

    // Rejects mismatched Trick wave record.
    const bad_trick =
        \\.{ .programs = .{ .programs = .{} }, .unites = .{.{ .record = 15, .wave_heights = .{0} }} }
    ;
    try std.testing.expectError(error.TrickWaveBindingDiffers, cuesFromActorsZon(allocator, bad_trick));

    // Rejects an out-of-range sound request.
    const bad_id =
        \\.{ .programs = .{ .programs = .{
        \\  .{ .id = "p", .instructions = .{.{ .command = .{ .sound = 70000 } }} },
        \\} } }
    ;
    try std.testing.expectError(error.InvalidSoundRequest, cuesFromActorsZon(allocator, bad_id));

    // Rejects malformed ZON.
    try std.testing.expectError(error.InvalidActorsZon, cuesFromActorsZon(allocator, ".{ .programs = "));
}

test "verifyDispatcherPins rejects blank or truncated MAIN.EXE" {
    const allocator = std.testing.allocator;
    const tiny: [16]u8 = @splat(0);
    try std.testing.expectError(error.SourceShort, verifyDispatcherPins(&tiny, false));

    const blank = try allocator.alloc(u8, 0x80158000 - items.main_base);
    defer allocator.free(blank);
    @memset(blank, 0);
    try std.testing.expectError(error.DispatcherChanged, verifyDispatcherPins(blank, false));
}

test "cueZon preserves ordinary and timed cue fields in ZON" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const ordinary = CueEntry{
        .id = 0x52a,
        .bank = 0,
        .program = 1,
        .note = 37,
        .table_level = 30,
        .sample = 40,
        .pitch = 2048,
        .reverb = true,
        .retrigger = true,
        .sample_sha256 = @splat('a'),
        .restore_stream = true,
        .path = "052a.wav",
        .frames = 76048,
        .sha256 = @splat('b'),
    };
    const ord_zon = try zon.stringifyAlloc(a, try cueZon(a, ordinary));
    try std.testing.expect(std.mem.indexOf(u8, ord_zon, ".id = 1322") != null);
    try std.testing.expect(std.mem.indexOf(u8, ord_zon, ".restore_stream = true") != null);
    try std.testing.expect(std.mem.indexOf(u8, ord_zon, ".path = \"052a.wav\"") != null);

    const timed = CueEntry{
        .id = 0x813,
        .bank = 0,
        .program = 2,
        .note = 40,
        .tone_index = 3,
        .table_level = 45,
        .duration_updates = 8,
        .sample = 12,
        .pitch = 4096,
        .reverb = false,
        .retrigger = false,
        .sample_sha256 = @splat('c'),
        .occupied_updates = 12,
        .pitch_delta = 1,
        .path = "0813.wav",
        .frames = 8820,
        .sha256 = @splat('d'),
    };
    const timed_zon = try zon.stringifyAlloc(a, try cueZon(a, timed));
    try std.testing.expect(std.mem.indexOf(u8, timed_zon, ".tone_index = 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, timed_zon, ".occupied_updates = 12") != null);
    try std.testing.expect(std.mem.indexOf(u8, timed_zon, ".pitch_delta = 1") != null);
}

test "compileRequested matches export_battle_sfx.py byte-for-byte on live disc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    const entries = try iso.readCatalog(io, allocator, &image);
    defer iso.freeCatalog(allocator, entries);

    // Rich test vector covering:
    // - 0x501: unsigned-byte level wrap ((226 + 55) & 255 == 25)
    // - 0x505: unsupported (tone missing / layered / bank-dependent)
    // - 0x50c, 0x51a, 0x51b: ordinary slot-0 cues
    // - 0x52a: unsupported without restore_stream
    // - 0x570..0x572: Dwarves Trail slot-2 cues (bank 0x37 / C01.VA+VB)
    // - 0x813: founding timed cue with pitch_delta=1 -> schema v5
    // - 0x819: standard timed cue without pitch_delta
    // - 0x1000: Vault alias for the distinct C02 sample of source cue 0x570
    // Intentionally unsorted + duplicate 0x501 to verify sort/dedup.
    const requested = [_]u16{ 0x819, 0x501, 0x572, 0x505, 0x50c, 0x501, 0x51a, 0x813, 0x51b, 0x52a, 0x571, 0x570, vault_boar_attack };
    var output = try compileRequested(io, allocator, &image, entries, &requested);
    defer output.deinit(allocator);

    try std.testing.expectEqualStrings("suikoden-battle-sfx/6", output.schema);
    try std.testing.expect(std.mem.indexOf(u8, output.manifest, ".schema = \"suikoden-battle-sfx/6\"") != null);

    const ExpectedCue = struct { id: u16, frames: u32, sha256: []const u8 };
    const reference = try readAudioFixture([]const ExpectedCue, "battle_cues.zon");
    defer reference.deinit();
    const expected_cues = reference.value;
    try std.testing.expectEqual(expected_cues.len, output.cues.len);
    try std.testing.expectEqual(expected_cues.len, output.wavs.len);
    for (expected_cues, output.cues, output.wavs) |exp, cue, wav| {
        try std.testing.expectEqual(exp.id, cue.id);
        try std.testing.expectEqual(exp.frames, cue.frames);
        try std.testing.expectEqualStrings(exp.sha256, &cue.sha256);
        try std.testing.expectEqual(@as(usize, 44 + exp.frames * 4), wav.bytes.len);
        const wav_sha = identity.sha256Hex(wav.bytes);
        try std.testing.expectEqualStrings(exp.sha256, &wav_sha);
    }

    try std.testing.expectEqual(@as(usize, 2), output.unsupported.len);
    try std.testing.expectEqual(@as(u16, 0x505), output.unsupported[0].id);
    try std.testing.expectEqualStrings("tone is missing, layered or bank-dependent", output.unsupported[0].reason);
    try std.testing.expectEqual(@as(u16, 0x52a), output.unsupported[1].id);
    try std.testing.expectEqualStrings("sound request also changes stream volume", output.unsupported[1].reason);

    // Schema v1, v2, v3 manifest checks.
    var v1 = try compileRequested(io, allocator, &image, entries, &[_]u16{0x501});
    defer v1.deinit(allocator);
    try std.testing.expectEqualStrings("suikoden-battle-sfx/1", v1.schema);
    try std.testing.expect(std.mem.indexOf(u8, v1.manifest, ".schema = \"suikoden-battle-sfx/1\"") != null);

    var v2 = try compileRequested(io, allocator, &image, entries, &[_]u16{ 0x501, 0x819 });
    defer v2.deinit(allocator);
    try std.testing.expectEqualStrings("suikoden-battle-sfx/2", v2.schema);
    try std.testing.expect(std.mem.indexOf(u8, v2.manifest, ".schema = \"suikoden-battle-sfx/2\"") != null);

    var v3 = try compileRequested(io, allocator, &image, entries, &[_]u16{ 0x501, 0x572 });
    defer v3.deinit(allocator);
    try std.testing.expectEqualStrings("suikoden-battle-sfx/3", v3.schema);
    try std.testing.expect(std.mem.indexOf(u8, v3.manifest, ".schema = \"suikoden-battle-sfx/3\"") != null);
}

test "resolve handles restore_stream=true on 0x52a and retrigger=false on 0x520" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const main_body = (try iso.readReferenceMain(io, arena.allocator(), &image)).body;
    var banks = try commonBanks(io, allocator, &image, main_body);
    defer {
        for (&banks) |*b| b.deinit(allocator);
    }

    // restore_stream=true is rejected on anything other than 0x52a.
    const bad_restore = try resolve(main_body, 0x501, &banks, 0, true);
    try std.testing.expectEqualStrings("unqualified stream restoration cue", bad_restore.unsupported);

    const TimedExpect = struct { id: u16, occ: u16, frames: usize, pcm_sha: []const u8 };
    const reference = try readAudioFixture(struct {
        pcm_52a: []const u8,
        dice_landing_pcm: []const u8,
        timed_cases: []const TimedExpect,
    }, "battle_pcm.zon");
    defer reference.deinit();

    // 0x52a with restore_stream=true resolves and renders byte-exact PCM.
    const r52a = try resolve(main_body, 0x52a, &banks, 0, true);
    const entry52a = r52a.ok;
    try std.testing.expect(entry52a.restore_stream);
    try std.testing.expectEqual(@as(u8, 1), entry52a.program);
    try std.testing.expectEqual(@as(u8, 37), entry52a.note);
    try std.testing.expectEqual(@as(usize, 40), entry52a.sample);
    try std.testing.expectEqual(@as(u16, 2048), entry52a.pitch);
    const pcm = try renderPcm(allocator, entry52a, &banks);
    defer allocator.free(pcm);
    try std.testing.expectEqual(@as(usize, 304192), pcm.len);
    try std.testing.expectEqualStrings(reference.value.pcm_52a, &identity.sha256Hex(pcm));

    // 0x520 resolves with retrigger=false.
    const r520 = try resolve(main_body, 0x520, &banks, 0, false);
    try std.testing.expect(!r520.ok.retrigger);
    try std.testing.expect(r520.ok.reverb);
    try std.testing.expectEqual(@as(u16, 1579), r520.ok.pitch);

    // Unsupported classification branches.
    try std.testing.expectEqualStrings("different sound-command class", (try resolve(main_body, 0x401, &banks, 0, false)).unsupported);
    try std.testing.expectEqualStrings("unqualified timed sound request", (try resolve(main_body, 0x801, &banks, 0, false)).unsupported);
    try std.testing.expectEqualStrings("sound request also changes stream volume", (try resolve(main_body, 0x595, &banks, 0, false)).unsupported);
    try std.testing.expectEqualStrings("unqualified mode sound bank", (try resolve(main_body, 0x501, &banks, 2, false)).unsupported);
    try std.testing.expectEqualStrings("unqualified mode sound bank", (try resolve(main_body, dwarf_trail_wings, &banks, 1, false)).unsupported);

    // Remaining qualified timed cues (0x81b, 0x81e, 0x81f) match Python PCM byte-for-byte.
    for (reference.value.timed_cases) |tc| {
        const res = try resolve(main_body, tc.id, &banks, 0, false);
        const entry = res.ok;
        try std.testing.expectEqual(@as(?u16, tc.occ), entry.occupied_updates);
        try std.testing.expectEqual(@as(?u16, null), entry.pitch_delta);
        const tpcm = try renderPcm(allocator, entry, &banks);
        defer allocator.free(tpcm);
        try std.testing.expectEqual(tc.frames * 4, tpcm.len);
        try std.testing.expectEqualStrings(tc.pcm_sha, &identity.sha256Hex(tpcm));
    }

    // Slot-2 dice landing cue (0x5a1) from bank 0x4b matches Python PCM byte-for-byte.
    var bank4b = try loadBank(io, allocator, &image, main_body, dice_landing_bank_request, .{});
    defer bank4b.deinit(allocator);
    const r5a1 = try resolve(main_body, dice_landing, (&bank4b)[0..1], 2, false);
    try std.testing.expectEqual(@as(u16, 3158), r5a1.ok.pitch);
    const pcm5a1 = try renderPcm(allocator, r5a1.ok, (&bank4b)[0..1]);
    defer allocator.free(pcm5a1);
    try std.testing.expectEqual(@as(usize, 32794 * 4), pcm5a1.len);
    try std.testing.expectEqualStrings(reference.value.dice_landing_pcm, &identity.sha256Hex(pcm5a1));
}
