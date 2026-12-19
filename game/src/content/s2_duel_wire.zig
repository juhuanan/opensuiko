//! Immutable Suikoden II duel rules and the paired codec for duel/duels.zon.
//! No extractor, disc, platform, current fighter/HP, saved flag or Journey mode.
//! Callers authenticate their own existing retail start and lend an independent
//! source/stamp pair. Merely decoding this data does not enter a duel.
const std = @import("std");
const zon = @import("zon_load");
const Sha = std.crypto.hash.sha2.Sha256;

pub const Matchup = struct { consumer: usize, table: usize, contexts: [3][3]u8 };

pub const Ending = struct {
    ko_dispatch: usize,
    extra: union(enum) {
        none,
        dealt_damage_at_least: u16,
        hero_below_tenths: u8,
        hero_below_tenths_or_marked_defend: struct { tenths: u8, completed_round: u8 },
    },
};

pub const Command = enum(u2) { attack, defend, wild_attack };
pub const Policy = struct {
    kind: enum { weighted_three, weighted_two, weighted_two_with_initial_mark },
    attack_below: u8,
    defend_below: u8,
};

pub const Caption = struct { offset: usize, bytes: usize };
pub const Choices = [10][3]Caption;
pub const Fighter = struct {
    offset: usize,
    native_id: u8,
    // Native defaults, before the player is populated from campaign state.
    initial_hp: u16,
    maximum_hp: u16,
    native_stats: [7]u16,
    contexts: Choices,
};

pub const Material = struct { root_offset: usize, raw_return_flag: u32, stage_offset: usize, player: Fighter, opponent: Fighter, opponent_selector_offset: usize, opponent_policy: ?Policy };

pub const File = struct { path: []const u8, lba: u64, bytes: u64 };
pub const Program = struct { selector: u8, program: File, program_base: u32, previously_loaded: bool, next_context: Matchup, round_end: Ending, material_owner: enum { selector_disc_read, embedded_in_resident_program }, data_file: ?File, data_base: u32, material: Material };

pub const schema = "suikoden2-duel-package/1";
pub const max_bytes = 256 * 1024;
pub const retail_content = "a7a55fa7b26d49ed950357cef374ed2ffa9688dce8daa5ddad19ea85a8fdee19";
const retail_sources = "b30be906133df9a2d16137d5198137362786f41d6e1695a5d29636d1ad64b7ca";
pub const commands: [3]Command = .{ .attack, .defend, .wild_attack };
const Hash = [32]u8;
const names = [_][]const u8{ "B2", "D", "D3", "J", "A3", "D2", "A4" };

/// Immutable source facts, including offsets for captions (never their text).
/// Fighter defaults, dialogue offsets and a KO predicate describe source data,
/// not current actor HP, authored story flags, a resident buffer or a live duel.
pub const Entry = struct {
    rules: Program,
    program_sha256: []const u8,
    material_sha256: ?[]const u8,
};
pub const Packet = struct {
    schema: []const u8,
    executable_sha256: []const u8,
    commands: [3]Command,
    programs: [7]Entry,
    content_sha256: []const u8,

    pub fn program(p: *const Packet, selector: u8) ?*const Entry {
        if (selector >= p.programs.len or p.programs[selector].rules.selector != selector) return null;
        return &p.programs[selector];
    }
    pub fn validate(p: *const Packet, a: std.mem.Allocator, expected: []const u8) !void {
        if (!std.mem.eql(u8, p.schema, schema) or !std.meta.eql(p.commands, commands)) return error.InvalidNativeDuelSchema;
        if (!std.mem.eql(u8, expected, retail_content)) return error.UnrecognizedDuelClaim;
        const actual = try p.contentHash(a);
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(actual, .lower), expected) or !std.mem.eql(u8, p.content_sha256, expected)) return error.DuelPackageMismatch;
    }
    fn contentHash(p: *const Packet, a: std.mem.Allocator) !Hash {
        var physical = Sha.init(.{});
        physical.update("opensuiko-s2-duel-sources/1\x00");
        physical.update(&try unhex(p.executable_sha256));
        var rules: [7]Program = undefined;
        for (&p.programs, 0..) |*row, i| {
            const r = row.rules;
            if (r.selector != i or r.previously_loaded != (i == 6) or
                !matchesPath(r.program.path, "IPRG_", names[i])) return error.InvalidNativeDuelSelector;
            physical.update(&.{r.selector});
            try hashFile(&physical, r.program, row.program_sha256);
            if (i == 6) {
                if (r.material_owner != .embedded_in_resident_program or r.data_file != null or row.material_sha256 != null or r.program_base != r.data_base) return error.WrongDuelMaterialOwner;
                physical.update(&.{0});
            } else {
                const src = r.data_file orelse return error.WrongDuelMaterialOwner;
                const h = row.material_sha256 orelse return error.WrongDuelMaterialOwner;
                if (r.material_owner != .selector_disc_read or !matchesPath(src.path, "IDAT_", names[i]) or r.data_base != 0x8002b000) return error.WrongDuelMaterialOwner;
                physical.update(&.{1});
                try hashFile(&physical, src, h);
            }
            rules[i] = r;
        }
        const sources = physical.finalResult();
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(sources, .lower), retail_sources)) return error.UnrecognizedDuelSource;
        // Canonical projection of typed rows. The independently captured
        // original seven-row projection has exactly these bytes; the raw
        // standalone/legacy audit is nevertheless never a valid package.
        const normalized = try compact(a, .{ .programs = rules });
        defer a.free(normalized);
        var content = Sha.init(.{});
        content.update("opensuiko-s2-duel-package/1\x00");
        content.update(&sources);
        content.update(&sha256(normalized));
        return content.finalResult();
    }
    pub fn contentHashRegional(p: *const Packet, a: std.mem.Allocator) ![64]u8 {
        if (!std.mem.eql(u8, p.schema, schema) or !std.mem.eql(Command, &p.commands, &commands)) return error.InvalidDuelPackage;
        var physical = Sha.init(.{});
        physical.update("opensuiko-s2-duel-sources/1\x00");
        physical.update(&try unhex(p.executable_sha256));
        var rules: [7]Program = undefined;
        for (p.programs, 0..) |row, i| {
            const r = row.rules;
            if (r.selector != i or r.previously_loaded != (i == 6) or
                !matchesPath(r.program.path, "IPRG_", names[i])) return error.InvalidNativeDuelSelector;
            physical.update(&.{r.selector});
            try hashFile(&physical, r.program, row.program_sha256);
            if (i == 6) {
                if (r.material_owner != .embedded_in_resident_program or r.data_file != null or row.material_sha256 != null or r.program_base != r.data_base) return error.WrongDuelMaterialOwner;
                physical.update(&.{0});
            } else {
                const src = r.data_file orelse return error.WrongDuelMaterialOwner;
                const h = row.material_sha256 orelse return error.WrongDuelMaterialOwner;
                if (r.material_owner != .selector_disc_read or !matchesPath(src.path, "IDAT_", names[i]) or r.data_base != 0x8002b000) return error.WrongDuelMaterialOwner;
                physical.update(&.{1});
                try hashFile(&physical, src, h);
            }
            rules[i] = r;
        }
        const sources = physical.finalResult();
        const normalized = try compact(a, .{ .programs = rules });
        defer a.free(normalized);
        var content = Sha.init(.{});
        content.update("opensuiko-s2-duel-package/1\x00");
        content.update(&sources);
        content.update(&sha256(normalized));
        return std.fmt.bytesToHex(content.finalResult(), .lower);
    }
    pub fn validateRegional(p: *const Packet, a: std.mem.Allocator, expected: []const u8) !void {
        const computed = try p.contentHashRegional(a);
        if (!std.mem.eql(u8, p.content_sha256, &computed) or !std.mem.eql(u8, expected, &computed))
            return error.DuelPackageContentMismatch;
    }
    pub fn encode(p: *const Packet, a: std.mem.Allocator) ![]u8 {
        try p.validate(a, retail_content);
        return compact(a, p.*);
    }
    pub fn encodeRegional(p: *const Packet, a: std.mem.Allocator) ![]u8 {
        try p.validateRegional(a, p.content_sha256);
        return compact(a, p.*);
    }
};
fn matchesPath(path: []const u8, comptime prefix: []const u8, suffix: []const u8) bool {
    const expected = "CDROM/260_IKKI/" ++ prefix;
    return path.len == expected.len + suffix.len + 4 and std.mem.startsWith(u8, path, expected) and
        std.mem.eql(u8, path[expected.len..][0..suffix.len], suffix) and std.mem.endsWith(u8, path, ".BIN");
}
pub fn sha256(b: []const u8) Hash {
    var h: Hash = undefined;
    Sha.hash(b, &h, .{});
    return h;
}
fn unhex(b: []const u8) !Hash {
    if (b.len != 64) return error.InvalidDuelFingerprint;
    var h: Hash = undefined;
    _ = std.fmt.hexToBytes(&h, b) catch return error.InvalidDuelFingerprint;
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(h, .lower), b)) return error.InvalidDuelFingerprint;
    return h;
}
fn hashFile(h: *Sha, info: File, hex: []const u8) !void {
    const sector = std.math.cast(u32, info.lba) orelse return error.UnrecognizedDuelSource;
    const len = std.math.cast(u32, info.bytes) orelse return error.UnrecognizedDuelSource;
    var nums: [8]u8 = undefined;
    std.mem.writeInt(u32, nums[0..4], sector, .little);
    std.mem.writeInt(u32, nums[4..8], len, .little);
    h.update(info.path);
    h.update(&.{0});
    h.update(&nums);
    h.update(&try unhex(hex));
}

fn compact(a: std.mem.Allocator, value: anytype) ![]u8 {
    return zon.stringifyAllocOptions(a, value, .{ .emit_default_optional_fields = false, .whitespace = true });
}
pub const Origin = enum { unverified, selected_area_preview, retail_new_game };
/// Supplied by an independent, already validated package owner. A filename
/// or idat_00..06 list does not witness the BOOT+journey+new_game origin.
/// The existing s2_provenance.zon has no claim on legacy packages.
pub const Pair = struct { origin: Origin, executable_sha256: ?[]const u8, expected_sha256: ?[]const u8, regional: bool = false, allow_modified: bool = false };
pub const Binding = union(enum) { s1, s2: Pair };
pub fn Parsed(comptime S1: type) type {
    return union(enum) {
        s1: S1.ParsedContent,
        s2: zon.Parsed(Packet),
        pub fn deinit(v: @This()) void {
            switch (v) {
                inline else => |arm| arm.deinit(),
            }
        }
    };
}
/// The standalone typed codec never activates a route. The original S1
/// implementation, not a cloned rules type, handles the S1 schema.
pub fn decode(comptime S1: type, a: std.mem.Allocator, bytes: []const u8, binding: Binding) !Parsed(S1) {
    if (binding == .s2 and bytes.len > max_bytes) return error.DuelPackageTooLarge;
    const hdr = try zon.parseWire(struct { schema: ?[]const u8 = null }, a, bytes, .{ .ignore_unknown_fields = true });
    defer hdr.deinit();
    const tag = hdr.value.schema orelse return error.MissingDuelPackageSchema;
    if (std.mem.eql(u8, tag, S1.schema)) {
        if (binding != .s1) return error.WrongDuelPackageKind;
        return .{ .s1 = try S1.load(a, bytes) };
    }
    if (!std.mem.eql(u8, tag, schema) or binding != .s2) return error.WrongDuelPackageKind;
    const pair = binding.s2;
    if (pair.origin != .retail_new_game) return error.UnverifiedDuelPackageOrigin;
    if (pair.allow_modified) {
        const p = try zon.parseWire(Packet, a, bytes, .{});
        errdefer p.deinit();
        _ = try p.value.contentHashRegional(a);
        return .{ .s2 = p };
    }
    const boot = pair.executable_sha256 orelse return error.MissingDuelPackageProvenance;
    const expected = pair.expected_sha256 orelse return error.MissingDuelPackageProvenance;
    _ = unhex(boot) catch return error.UnrecognizedDuelClaim;
    if (!pair.regional and !std.mem.eql(u8, expected, retail_content)) return error.UnrecognizedDuelClaim;
    const p = try zon.parseWire(Packet, a, bytes, .{});
    errdefer p.deinit();
    // Tie the independently observed disc to this packet. The pinned set
    // fingerprint below authenticates the original executable and every
    // physical program/material, so no separate retail definition is needed.
    if (pair.regional) {
        try p.value.validateRegional(a, expected);
    } else {
        try p.value.validate(a, expected);
    }
    if (!std.mem.eql(u8, p.value.executable_sha256, boot)) return error.S2DuelDiscSourceMismatch;
    return .{ .s2 = p };
}
