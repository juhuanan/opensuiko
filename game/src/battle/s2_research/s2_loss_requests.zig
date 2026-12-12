//! BC038/BC05C make two distinct requests, with 8F074 between them.
//! These owners model an audio control write and CD pre-seek submission,
//! respectively. Neither renders sound, completes a read, returns to field,
//! or substitutes for the outer teardown owner.
const std = @import("std");

pub const Binding = struct {
    owner: *const anyopaque,
    visit: u64,
    generation: u64,

    fn matches(a: Binding, b: Binding) bool {
        return a.generation != 0 and std.meta.eql(a, b);
    }
};
pub const Pair = struct { region: u8, area: u8 };
pub const Extent = struct { lba: u32, bytes: u32 };
pub const Area = struct {
    pair: Pair,
    lba: u32,
    bytes: u32,
    descriptor: u32,

    pub const vb17: Area = .{ .pair = .{ .region = 1, .area = 16 }, .lba = 59445, .bytes = 264100, .descriptor = 0x800e8674 };
    pub const vc02: Area = .{ .pair = .{ .region = 2, .area = 1 }, .lba = 62142, .bytes = 297860, .descriptor = 0x800e87ec };

    pub fn validate(a: Area) !void {
        if (a.pair.region >= 11 or a.lba == 0 or a.bytes == 0 or a.descriptor == 0 or a.descriptor & 3 != 0)
            return error.UnboundS2LossFieldBank;
    }

    /// Project the genuine 9299C loader row from the authenticated SLUS
    /// using the caller's independently measured physical directory extent.
    /// The adjacent region-table pointer bounds the area indices. Only
    /// this normalized descriptor enters the runtime field directory.
    pub fn fromOriginal(pair: Pair, exe: []const u8, extent: Extent) !Area {
        if (pair.region >= 11 or !matchesHex(exe, "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1"))
            return error.UnboundS2LossOriginal;
        const region_row = 0x800eb7e0 + 4 * @as(u32, pair.region);
        const begin = try exeWord(exe, region_row);
        const end = try exeWord(exe, region_row + 4);
        const delta = 4 * @as(u32, pair.area);
        if (end <= begin or delta + 4 > end - begin) return error.UnboundS2LossOriginal;
        const desc = try exeWord(exe, begin + delta);
        if (desc > std.math.maxInt(u32) - 4 or try exeWord(exe, desc) != extent.bytes or try exeWord(exe, desc + 4) != extent.lba)
            return error.UnboundS2LossOriginal;
        const a = Area{ .pair = pair, .lba = extent.lba, .bytes = extent.bytes, .descriptor = desc };
        try a.validate();
        return a;
    }
};
fn matchesHex(bytes: []const u8, hex: []const u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), hex);
}
fn exeWord(exe: []const u8, va: u32) !u32 {
    if (exe.len < 2048 or va & 3 != 0) return error.UnboundS2LossOriginal;
    const base = std.mem.readInt(u32, exe[24..28], .little);
    if (va < base) return error.UnboundS2LossOriginal;
    const offset: usize = 2048 + @as(usize, va - base);
    if (offset > exe.len or exe.len - offset < 4) return error.UnboundS2LossOriginal;
    return std.mem.readInt(u32, exe[offset..][0..4], .little);
}

pub const AudioPrior = union(enum) {
    unbound,
    // A genuinely fresh logical port audio owner, not a claim about retail
    // state. It contains no sequence on which to place a stop command.
    portable_fresh,
    native_disabled: u8, // source mode other than 2
    native_empty, // mode 2, channel-1 control +16 is null
    native_sequence: struct {
        identity: *const anyopaque,
        playback_state: i16, // BA3B4's effective channel-1 status, including its refresh
    },
};
pub const Stop = struct {
    sequence: *const anyopaque,
    opcode: u16 = 10,
    channel: u8 = 1,
    command22: u16 = 1,
    argument26: u16 = 1,
};
pub const MusicResult = union(enum) {
    no_sequence_portable,
    no_sequence_native,
    disabled_native: u8,
    gated_sequence_state: i16,
    issued: Stop,
};

/// AF704(17) also touches type-0x20 cue rows and the SPU transfer/voice
/// owner. An empty channel 1 alone is not proof those owners are idle.
pub const ReleasePrior = enum {
    unbound,
    // The actual portable service carries no cue rows, SPU/CD transfer or
    // voice ownership. This is not a substitute for native device teardown.
    portable_no_owners,
};
pub const ReleaseResult = union(enum) {
    no_portable_owners,
    disabled_native: u8,
};

/// Logical channel-1 owner. A Stop remains its real pending request until
/// the declared service consumes it; this is not a sound-playback receipt.
pub const Music = struct {
    binding: Binding,
    service: *const anyopaque,
    prior: AudioPrior,
    pending: ?Stop = null,
    observed: ?MusicResult = null,
    release_prior: ReleasePrior = .unbound,
    observed_release: ?ReleaseResult = null,
    anchor: ?*const Music = null,
    bound_service: ?*const anyopaque = null,

    pub fn plan10(m: *const Music, b: Binding) !MusicResult {
        if (!m.binding.matches(b) or m.anchor != null or m.bound_service != null or m.observed != null or m.pending != null) return error.StaleS2LossAudio;
        return switch (m.prior) {
            .unbound => error.UnboundS2LossAudio,
            .portable_fresh => .no_sequence_portable,
            .native_empty => .no_sequence_native,
            .native_disabled => |mode| if (mode == 2) error.UnboundS2LossAudio else .{ .disabled_native = mode },
            .native_sequence => |s| switch (s.playback_state) {
                3, 4 => .{ .gated_sequence_state = s.playback_state },
                else => .{ .issued = .{ .sequence = s.identity } },
            },
        };
    }

    pub fn observe10(m: *Music, b: Binding) !MusicResult {
        // AF730→AF7CC jump slot 10→AFB0C. This is a pending channel
        // control command write, NOT the field BGM fade approximation.
        const out = try m.plan10(b);
        if (out == .issued) m.pending = out.issued;
        m.observed = out;
        m.bound_service = m.service;
        m.anchor = m;
        return out;
    }

    /// BB4BC→AF704(17) before BBB60. Unlike command 10, the native-ready
    /// branch first tears down type-0x20 rows (B91B8), then releases SPU
    /// transfer/voice state (B2160). Consuming a channel-1 Stop cannot prove
    /// either operation; fail closed rather than marking native cleanup done.
    pub fn plan17(m: *const Music, b: Binding) !ReleaseResult {
        if (!m.binding.matches(b) or m.anchor != m or m.bound_service != m.service or m.observed == null or m.observed_release != null)
            return error.StaleS2LossAudio;
        const initial = m.observed.?;
        switch (m.prior) {
            .native_disabled => |mode| {
                if (mode != 2 and initial == .disabled_native and initial.disabled_native == mode and m.pending == null)
                    return .{ .disabled_native = mode };
            },
            .portable_fresh => {
                if (m.release_prior == .portable_no_owners and initial == .no_sequence_portable and m.pending == null)
                    return .no_portable_owners;
            },
            else => {},
        }
        return error.UnboundS2LossAudioRelease;
    }

    pub fn observe17(m: *Music, b: Binding) !ReleaseResult {
        const result = try m.plan17(b);
        m.observed_release = result;
        return result;
    }

    pub fn take(m: *Music, b: Binding, service: *const anyopaque, issued: Stop) !Stop {
        if (!m.binding.matches(b) or m.anchor != m or m.bound_service != m.service or m.bound_service != service or
            !std.meta.eql(issued, m.pending orelse return error.StaleS2LossAudio)) return error.StaleS2LossAudio;
        m.pending = null;
        return issued;
    }
};

/// +5/+6 or +7/+8 of the actual live field context. `empty` means the
/// explicit paired FF sentinels, not a missing source or unknown residency.
pub const Bank = union(enum) {
    unbound,
    empty,
    loaded: *const Area,
};
pub const Seek = struct {
    area: Area,
    directory_row: *const Area,
    argument: u8,
    bank: u1,
    // 7A86C issues Setloc/check then SeekL. There is deliberately no read.
    source: u32 = 0x8007a86c,
};
pub const FieldResult = union(enum) { empty: u1, issued: Seek };

pub const Field = struct {
    binding: Binding,
    reader: *const anyopaque,
    current_bank: u1,
    banks: [2]Bank,
    directory: []const Area, // caller-owned rows already projected from the original source
    pending: ?Seek = null,
    observed: ?FieldResult = null,
    anchor: ?*const Field = null,
    issued_binding: ?struct {
        reader: *const anyopaque,
        directory: []const Area,
        current_bank: u1,
        current: *const Area,
        current_value: Area,
    } = null,

    fn member(f: *const Field, a: *const Area) !void {
        try a.validate();
        var bound = false;
        for (f.directory) |*row| {
            if (!std.meta.eql(row.pair, a.pair)) continue;
            if (row != a or bound) return error.UnboundS2LossFieldBank;
            bound = true;
        }
        if (!bound) return error.UnboundS2LossFieldBank;
    }

    pub fn planPreseek(f: *const Field, b: Binding, origin: Pair, argument: u8) !FieldResult {
        if (!f.binding.matches(b) or f.anchor != null or f.issued_binding != null or f.observed != null or f.pending != null) return error.StaleS2LossField;
        if (argument != 0) return error.UnboundS2LossFieldArgument; // ordinary flags-zero branch only
        const current = switch (f.banks[f.current_bank]) {
            .loaded => |a| a,
            else => return error.UnboundS2LossFieldBank,
        };
        try f.member(current);
        if (!std.meta.eql(origin, current.pair)) return error.StaleS2LossField;
        // 92C24 chooses the opposite pair for zero argument. 906FC..90748
        // assigns those pairs only when each bank really loads, independently
        // of the selected battle/floor. 92ABC/92B74 skip paired FF values.
        const other = f.current_bank ^ 1;
        return switch (f.banks[other]) {
            .unbound => error.UnboundS2LossFieldBank,
            .empty => .{ .empty = other },
            .loaded => |area| blk: {
                try f.member(area);
                break :blk .{ .issued = .{ .area = area.*, .directory_row = area, .argument = argument, .bank = other } };
            },
        };
    }

    pub fn preseek(f: *Field, b: Binding, origin: Pair, argument: u8) !FieldResult {
        const out = try f.planPreseek(b, origin, argument);
        if (out == .issued) f.pending = out.issued;
        const current = f.banks[f.current_bank].loaded;
        f.issued_binding = .{ .reader = f.reader, .directory = f.directory, .current_bank = f.current_bank, .current = current, .current_value = current.* };
        f.observed = out;
        f.anchor = f;
        return out;
    }

    /// The bound reader acquires the request, not a read receipt. No field
    /// switch, CD latency, or completed load is represented.
    pub fn take(f: *Field, b: Binding, reader: *const anyopaque, issued: Seek) !Seek {
        const pin = f.issued_binding orelse return error.StaleS2LossField;
        if (!f.binding.matches(b) or f.anchor != f or pin.reader != f.reader or pin.reader != reader or
            pin.directory.ptr != f.directory.ptr or pin.directory.len != f.directory.len or pin.current_bank != f.current_bank or
            f.banks[f.current_bank] != .loaded or f.banks[f.current_bank].loaded != pin.current or !std.meta.eql(pin.current.*, pin.current_value) or
            !std.meta.eql(issued, f.pending orelse return error.StaleS2LossField) or
            f.banks[issued.bank] != .loaded or f.banks[issued.bank].loaded != issued.directory_row or
            !std.meta.eql(issued.directory_row.*, issued.area)) return error.StaleS2LossField;
        try f.member(pin.current);
        try f.member(issued.directory_row);
        f.pending = null;
        return issued;
    }
};

test "BC038 records real logical control and BC05C seeks only the other bound field bank" {
    var q: u8 = 0;
    var service: u8 = 0;
    var reader: u8 = 0;
    var sequence: u8 = 0;
    const b = Binding{ .owner = &q, .visit = 8, .generation = 1 };
    var sound = Music{ .binding = b, .service = &service, .prior = .{ .native_sequence = .{ .identity = &sequence, .playback_state = 1 } } };
    const directory = [_]Area{ Area.vb17, Area.vc02 };
    var copied_row = directory[1];
    copied_row.bytes = directory[1].bytes;
    var field = Field{ .binding = b, .reader = &reader, .current_bank = 0, .banks = .{ .{ .loaded = &directory[0] }, .unbound }, .directory = &directory };
    try std.testing.expectError(error.UnboundS2LossFieldBank, field.planPreseek(b, Area.vb17.pair, 0));
    try std.testing.expect(field.pending == null);
    field.banks[1] = .{ .loaded = &copied_row };
    try std.testing.expectError(error.UnboundS2LossFieldBank, field.planPreseek(b, Area.vb17.pair, 0));
    field.banks[1] = .{ .loaded = &directory[1] };
    try std.testing.expectError(error.StaleS2LossField, field.planPreseek(b, Area.vc02.pair, 0));
    const m = (try sound.observe10(b)).issued;
    try std.testing.expectEqual(Stop{ .sequence = &sequence }, m);
    const seek = (try field.preseek(b, Area.vb17.pair, 0)).issued;
    try std.testing.expectEqual(Area.vc02, seek.area);
    var cloned = field;
    try std.testing.expectError(error.StaleS2LossField, cloned.take(b, &reader, seek));
    try std.testing.expectError(error.StaleS2LossField, field.take(b, &service, seek));
    field.reader = &service;
    try std.testing.expectError(error.StaleS2LossField, field.take(b, &service, seek));
    field.reader = &reader;
    field.banks[1] = .{ .loaded = &copied_row };
    try std.testing.expectError(error.StaleS2LossField, field.take(b, &reader, seek));
    field.banks[1] = .{ .loaded = &directory[1] };
    try std.testing.expectEqual(seek, try field.take(b, &reader, seek));
    try std.testing.expectError(error.StaleS2LossField, field.preseek(b, Area.vb17.pair, 0));
    sound.service = &reader;
    try std.testing.expectError(error.StaleS2LossAudio, sound.take(b, &reader, m));
    sound.service = &service;
    try std.testing.expectEqual(m, try sound.take(b, &service, m));
    try std.testing.expectError(error.StaleS2LossAudio, sound.observe10(b));

    field = .{ .binding = b, .reader = &reader, .current_bank = 1, .banks = .{ .empty, .{ .loaded = &directory[1] } }, .directory = &directory };
    sound = .{ .binding = b, .service = &service, .prior = .portable_fresh };
    try std.testing.expectEqual(MusicResult.no_sequence_portable, try sound.observe10(b));
    try std.testing.expectEqual(FieldResult{ .empty = 0 }, try field.preseek(b, Area.vc02.pair, 0));
    try std.testing.expect(sound.pending == null and field.pending == null);
}

test "AF704 release requires explicit stable portable or mode-gated prior" {
    var owner: u8 = 0;
    var service: u8 = 0;
    var sequence: u8 = 0;
    const b = Binding{ .owner = &owner, .visit = 1, .generation = 3 };
    var m = Music{ .binding = b, .service = &service, .prior = .portable_fresh };
    try std.testing.expectError(error.StaleS2LossAudio, m.plan17(b));
    _ = try m.observe10(b);
    try std.testing.expectError(error.UnboundS2LossAudioRelease, m.observe17(b));
    try std.testing.expect(m.observed_release == null);
    m.release_prior = .portable_no_owners;
    try std.testing.expectEqual(ReleaseResult.no_portable_owners, try m.plan17(b));
    var copied = m;
    try std.testing.expectError(error.StaleS2LossAudio, copied.observe17(b));
    m.service = &owner;
    try std.testing.expectError(error.StaleS2LossAudio, m.observe17(b));
    m.service = &service;
    try std.testing.expectEqual(ReleaseResult.no_portable_owners, try m.observe17(b));
    try std.testing.expectError(error.StaleS2LossAudio, m.observe17(b));

    m = .{ .binding = b, .service = &service, .prior = .{ .native_disabled = 1 } };
    _ = try m.observe10(b);
    try std.testing.expectEqual(ReleaseResult{ .disabled_native = 1 }, try m.observe17(b));

    m = .{ .binding = b, .service = &service, .prior = .native_empty };
    _ = try m.observe10(b);
    try std.testing.expectError(error.UnboundS2LossAudioRelease, m.observe17(b));
    m = .{ .binding = b, .service = &service, .prior = .{ .native_sequence = .{ .identity = &sequence, .playback_state = 1 } } };
    const issued = (try m.observe10(b)).issued;
    _ = try m.take(b, &service, issued);
    try std.testing.expectError(error.UnboundS2LossAudioRelease, m.observe17(b));
    try std.testing.expect(m.observed_release == null);
}

test "retained SLUS confirms BC038 control branches and both field loader descriptors" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const a = scratch.allocator();
    const env = std.testing.environ;
    const path = env.getAlloc(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS") catch return error.SkipZigTest;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    const exe = try dir.readFileAlloc(io, "max_slus.bin", a, .limited(1024 * 1024));
    for ([_]struct { []const u8, Area }{ .{ "areas/VB17.BIN", Area.vb17 }, .{ "areas/VC02.BIN", Area.vc02 } }) |row| {
        const raw = try dir.readFileAlloc(io, row[0], a, .limited(1024 * 1024));
        try std.testing.expectEqual(row[1], try Area.fromOriginal(row[1].pair, exe, .{ .lba = row[1].lba, .bytes = @intCast(raw.len) }));
    }
    try std.testing.expectError(error.UnboundS2LossOriginal, Area.fromOriginal(Area.vb17.pair, exe, .{ .lba = Area.vb17.lba + 1, .bytes = Area.vb17.bytes }));
    try std.testing.expectError(error.UnboundS2LossOriginal, Area.fromOriginal(.{ .region = 1, .area = 21 }, exe, .{ .lba = Area.vc02.lba, .bytes = Area.vc02.bytes }));
    try std.testing.expectError(error.UnboundS2LossOriginal, Area.fromOriginal(.{ .region = 11, .area = 1 }, exe, .{ .lba = Area.vb17.lba, .bytes = Area.vb17.bytes }));
    // A third real descriptor verifies this is a table projection, not a
    // switch keyed by the two loss fixtures.
    try std.testing.expectEqual(Area{ .pair = .{ .region = 0, .area = 0 }, .lba = 53950, .bytes = 282504, .descriptor = 0x800e8474 }, try Area.fromOriginal(.{ .region = 0, .area = 0 }, exe, .{ .lba = 53950, .bytes = 282504 }));
    for ([_][2]u32{
        .{ 0x800bc038, 0x0c02bdc1 }, .{ 0x800bc03c, 0x2404000a }, .{ 0x800bc044, 0x0c023c1d },
        .{ 0x800bc054, 0x906427c0 }, .{ 0x800bc05c, 0x0c024b09 }, .{ 0x8006bec0, 0x800afb0c },
        .{ 0x800afb14, 0x8e020010 }, .{ 0x800afb34, 0x24030004 }, .{ 0x800afb50, 0x24030003 },
        .{ 0x800afb5c, 0xa602001a }, .{ 0x800afb64, 0xa6020016 }, .{ 0x80092c68, 0x0c024add },
        .{ 0x80092c78, 0x0c024aaf }, .{ 0x80092af8, 0x0c024a67 }, .{ 0x80092ba0, 0x0c024a67 },
        .{ 0x800929cc, 0x0c01ea1b }, .{ 0x8007a87c, 0x8c840004 }, .{ 0x8007a888, 0x24040002 },
        .{ 0x8007a8d4, 0x24040015 }, .{ 0x800bb4bc, 0x0c02bdc1 }, .{ 0x800bb4c0, 0x24040011 },
        .{ 0x800bb4d8, 0x0c02eed8 }, .{ 0x8006bedc, 0x800affe4 }, .{ 0x800affe4, 0x0c02e46e },
        .{ 0x800affec, 0x0c02c7e7 }, .{ 0x800b9204, 0x92230003 }, .{ 0x800b9208, 0x24020020 },
        .{ 0x800b9220, 0xa6200016 }, .{ 0x800b1fa4, 0x0c02c858 }, .{ 0x800b2174, 0x0c039a27 },
        .{ 0x800b2190, 0x0c02c6cc }, .{ 0x800b21ac, 0x0c039b13 }, .{ 0x800b21bc, 0x0c0398e7 },
    }) |r| try std.testing.expectEqual(r[1], try exeWord(exe, r[0]));
}
