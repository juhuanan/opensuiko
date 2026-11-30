//! Qualified war overlays, resolved through the pinned MAIN selector table.
const std = @import("std");
const catalog = @import("catalog.zig");
const items = @import("items.zig");
const identity = @import("identity.zig");

pub const base: u32 = 0x80010000;
pub const selector_count = 9;
const selector_table: u32 = 0x8016F258;

pub const Pin = struct {
    id: []const u8,
    file: []const u8,
    sha256: []const u8,
    // The v4 packet retains these separately measured setup clock samples.
    setup_calls: u32,
    attack_offset: usize,
    attack_count: usize,
};

fn pin(id: []const u8, comptime name: []const u8, sha: []const u8, calls: u32, start: usize, count: usize) Pin {
    return .{ .id = id, .file = "DATA/16_WAR/" ++ name, .sha256 = sha, .setup_calls = calls, .attack_offset = start, .attack_count = count };
}

// Hashes and attack table extents independently resolve in export_war_rules.py.
const pins: [selector_count]Pin = .{
    pin("pannu_yakuta", "WAR_KUWA.BIN", "e9a1bcb3740db7b15b62060da21aa28bc4a428e99b6280282efb6792c3ff8d73", 0x8B62, 0x1BBA0, 5),
    pin("garan", "WAR_GARA.BIN", "c6e38dc3647cb79e413ea09013870a0d95581d6ac3235e6eede9865d401fe46b", 0x7F1E, 0x1BB90, 5),
    pin("scarleticia_pollen", "WAR_SCA1.BIN", "42ad9c22d25c0710ab177b9cd8bbd85dfd62794f25bc9575437624ddb34ace17", 0x3F46, 0x1B09C, 5),
    pin("scarleticia_antidote", "WAR_SCA2.BIN", "68b6cfb5e8a21e7ac93c4eb3b84b794aa019382f164f4d91306480cd292e9a2f", 0x77A2, 0x1BBA0, 5),
    pin("teo_before_fire_spear", "WAR_TEO1.BIN", "2090f2859a760f440b04c6bade0e1265656c84c798486baa0d799d5dd67f79a7", 0x4078, 0x1B158, 3),
    pin("teo_fire_spear", "WAR_TEO2.BIN", "de284e528fe519c5d075d0f3ebd627ae92965fb751a2735722e8586f1b127843", 0x4078, 0x1B338, 3),
    pin("northern_checkpoint", "WAR_KITA.BIN", "18d13a93266513bc57eba3fbd55e8de2fb237e6c6bd92c06c8b4390ab3c23838", 0x567A, 0x1BBA4, 5),
    pin("shasarazade", "WAR_SHAS.BIN", "20d8cbca7c4fb6f2abb66b1f983b38faf04100e0f9956936fa5de7e9dd694ccb", 0x716E, 0x1BBB0, 5),
    pin("gregminster", "WAR_LAST.BIN", "b24ae30483acee33e78515fed86fc9d4b1ec39aa2b5befa11950b4573ac5375d", 0x68D0, 0x1BB9C, 6),
};

pub const Provenance = struct { file: []const u8, lba: u32, size: u32, sha256: []const u8 };
pub const Overlay = struct {
    raw: []const u8,
    selector: usize,
    source: Provenance,
    contract: Pin,
};

pub fn bytes(raw: []const u8, at: usize, count: usize) ![]const u8 {
    if (at > raw.len or count > raw.len - at) return error.WarRecordOutsideSource;
    return raw[at..][0..count];
}

pub fn read(comptime T: type, raw: []const u8, at: usize) !T {
    const len = @sizeOf(T);
    return std.mem.readInt(T, (try bytes(raw, at, len))[0..len], .little);
}

pub fn offsetOf(raw: []const u8, pointer: u32, image_base: u32) !usize {
    if (pointer < image_base or pointer - image_base >= raw.len) return error.WarPointerOutsideSource;
    return pointer - image_base;
}

pub fn offset(raw: []const u8, pointer: u32) !usize {
    return offsetOf(raw, pointer, base);
}

pub fn signedImmediate(word: u32) i16 {
    return @bitCast(@as(u16, @truncate(word)));
}

pub fn addressFromHalves(raw: []const u8, at: usize) !u32 {
    const hi = try read(u32, raw, at);
    const lo = try read(u32, raw, at + 4);
    return (hi << 16) +% @as(u32, @bitCast(@as(i32, signedImmediate(lo))));
}

pub fn address(raw: []const u8, at: usize) !u32 {
    const hi = try read(u32, raw, at);
    const lo = try read(u32, raw, at + 4);
    if (hi >> 26 != 15 or (hi >> 16) & 31 != (lo >> 21) & 31) return error.UnrecognizedWarAddress;
    switch (lo >> 26) {
        9, 35, 40, 41 => {}, // addiu/lw/sb/sh
        else => return error.UnrecognizedWarAddress,
    }
    return addressFromHalves(raw, at);
}

pub fn callTarget(raw: []const u8, at: usize) !u32 {
    const instruction = try read(u32, raw, at);
    if (instruction >> 26 != 3) return error.UnrecognizedWarCall;
    const pc = base + @as(u32, @intCast(at));
    return ((pc + 4) & 0xF0000000) | ((instruction & 0x03FFFFFF) << 2);
}

pub fn mainBody(io: std.Io, allocator: std.mem.Allocator, image: anytype) ![]const u8 {
    return (try catalog.readReferenceMain(io, allocator, image)).body;
}

pub fn load(io: std.Io, allocator: std.mem.Allocator, image: anytype) ![selector_count]Overlay {
    const main = try mainBody(io, allocator, image);
    var overlays: [selector_count]Overlay = undefined;
    for (pins, &overlays, 0..) |contract, *overlay, selector| {
        const row = try read(u32, main, selector_table - items.main_base + selector * 4);
        const descriptor = try offsetOf(main, row, items.main_base);
        const size = try read(u32, main, descriptor);
        const lba = try read(u32, main, descriptor + 4);
        const raw = try image.extract(io, allocator, lba, size);
        const hash = identity.sha256Hex(raw);
        if (!std.mem.eql(u8, &hash, contract.sha256)) return error.WarOverlayDigestMismatch;
        overlay.* = .{
            .raw = raw,
            .selector = selector,
            .source = .{ .file = contract.file, .lba = lba, .size = size, .sha256 = contract.sha256 },
            .contract = contract,
        };
    }
    return overlays;
}
