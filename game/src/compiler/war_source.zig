//! Qualified war overlays, resolved through the pinned MAIN selector table.
const std = @import("std");
const catalog = @import("catalog.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");

pub const base: u32 = 0x80010000;
pub const selector_count = 9;
const selector_table: u32 = 0x8016F258;

pub const Pin = struct {
    id: []const u8,
    file: []const u8,
    // The v4 packet retains these separately measured setup clock samples.
    setup_calls: u32,
    attack_offset: usize,
    attack_count: usize,
};

fn pin(id: []const u8, comptime name: []const u8, calls: u32, start: usize, count: usize) Pin {
    return .{ .id = id, .file = "DATA/16_WAR/" ++ name, .setup_calls = calls, .attack_offset = start, .attack_count = count };
}

// Attack table extents independently resolve in export_war_rules.py.
const pins: [selector_count]Pin = .{
    pin("pannu_yakuta", "WAR_KUWA.BIN", 0x8B62, 0x1BBA0, 5),
    pin("garan", "WAR_GARA.BIN", 0x7F1E, 0x1BB90, 5),
    pin("scarleticia_pollen", "WAR_SCA1.BIN", 0x3F46, 0x1B09C, 5),
    pin("scarleticia_antidote", "WAR_SCA2.BIN", 0x77A2, 0x1BBA0, 5),
    pin("teo_before_fire_spear", "WAR_TEO1.BIN", 0x4078, 0x1B158, 3),
    pin("teo_fire_spear", "WAR_TEO2.BIN", 0x4078, 0x1B338, 3),
    pin("northern_checkpoint", "WAR_KITA.BIN", 0x567A, 0x1BBA4, 5),
    pin("shasarazade", "WAR_SHAS.BIN", 0x716E, 0x1BBB0, 5),
    pin("gregminster", "WAR_LAST.BIN", 0x68D0, 0x1BB9C, 6),
};

const japan_pins: [selector_count]Pin = .{
    pin("pannu_yakuta", "WAR_KUWA.BIN", 0x8B62, 0x1AFFC, 5),
    pin("garan", "WAR_GARA.BIN", 0x7F1E, 0x1AFEC, 5),
    pin("scarleticia_pollen", "WAR_SCA1.BIN", 0x3F46, 0x1A4F0, 5),
    pin("scarleticia_antidote", "WAR_SCA2.BIN", 0x77A2, 0x1AFFC, 5),
    pin("teo_before_fire_spear", "WAR_TEO1.BIN", 0x4078, 0x1A5AC, 3),
    pin("teo_fire_spear", "WAR_TEO2.BIN", 0x4078, 0x1A78C, 3),
    pin("northern_checkpoint", "WAR_KITA.BIN", 0x567A, 0x1B000, 5),
    pin("shasarazade", "WAR_SHAS.BIN", 0x716E, 0x1B00C, 5),
    pin("gregminster", "WAR_LAST.BIN", 0x68D0, 0x1AFF8, 6),
};

const japan_original_pins: [selector_count]Pin = .{
    pin("pannu_yakuta", "WAR_KUWA.BIN", 0x8B62, 0x1A61C, 5),
    pin("garan", "WAR_GARA.BIN", 0x7F1E, 0x1A60C, 5),
    pin("scarleticia_pollen", "WAR_SCA1.BIN", 0x3F46, 0x19C74, 5),
    pin("scarleticia_antidote", "WAR_SCA2.BIN", 0x77A2, 0x1A61C, 5),
    pin("teo_before_fire_spear", "WAR_TEO1.BIN", 0x4078, 0x19D2C, 3),
    pin("teo_fire_spear", "WAR_TEO2.BIN", 0x4078, 0x19EB8, 3),
    pin("northern_checkpoint", "WAR_KITA.BIN", 0x567A, 0x1A624, 5),
    pin("shasarazade", "WAR_SHAS.BIN", 0x716E, 0x1A628, 5),
    pin("gregminster", "WAR_LAST.BIN", 0x68D0, 0x1A618, 6),
};

pub const Provenance = struct { file: []const u8, lba: u32, size: u32, sha256: []const u8 };
pub const Overlay = struct {
    raw: []const u8,
    selector: usize,
    source: Provenance,
    contract: Pin,
    release: ps1.Id = .north_america_1_1,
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

pub const MainImage = struct {
    body: []const u8,
    layout: ps1.MainLayout,
};

pub fn mainForLayout(io: std.Io, allocator: std.mem.Allocator, image: anytype) !MainImage {
    const entries = try catalog.readCatalog(io, allocator, image);
    const exe = try ps1.executables(io, allocator, image, entries);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    return .{ .body = exe.main.body, .layout = layout };
}

pub fn mainBody(io: std.Io, allocator: std.mem.Allocator, image: anytype) ![]const u8 {
    return (try mainForLayout(io, allocator, image)).body;
}

pub fn load(io: std.Io, allocator: std.mem.Allocator, image: anytype) ![selector_count]Overlay {
    const main_info = try mainForLayout(io, allocator, image);
    const main = main_info.body;
    const table_va = main_info.layout.data(selector_table);
    var overlays: [selector_count]Overlay = undefined;
    const active_pins = switch (main_info.layout.id) {
        .japan_1_1 => japan_pins,
        .japan_original => japan_original_pins,
        else => pins,
    };
    for (active_pins, &overlays, 0..) |contract, *overlay, selector| {
        const row = try read(u32, main, table_va - items.main_base + selector * 4);
        const descriptor = try offsetOf(main, row, items.main_base);
        const size = try read(u32, main, descriptor);
        const lba = try read(u32, main, descriptor + 4);
        const raw = try image.extract(io, allocator, lba, size);
        overlay.* = .{
            .raw = raw,
            .selector = selector,
            .source = .{ .file = contract.file, .lba = lba, .size = size, .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(raw)) },
            .contract = contract,
            .release = main_info.layout.id,
        };
    }
    return overlays;
}
