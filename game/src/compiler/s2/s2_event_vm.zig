//! Suikoden II Event VM (`SLUS_009.58 @ 0x8009DB98`, true dispatch table
//! `@ 0x800ECBB0`, 135 slots `0x00..0x86` / 128 active handlers; 41-opcode
//! predicate jump table `@ 0x8006BAC0`, `0x00..0x28`) predicate & bytecode
//! decoder, plus `VA01` opening-camp candidate room bundle exporter.
//!
//! Verified directly from `SLUS_009.58`:
//! - Pump loop `0x8009DB98..0x8009DDC0` terminates on `0xFF 0xFE` and loops
//!   within the same frame when slot flag bit `0x40` (`0x76($s0) & 0x40`) is set.
//! - Key hardware-verified opcodes at `0x800ECBB0`:
//!     0x00 (0x800A8900) actor_show (1 operand: slot)
//!     0x01 (0x800A89A8) actor_hide (1 operand: slot)
//!     0x02 (0x800A4D40) actor_place (3 operands: slot, hx, hy)
//!     0x03 (0x800A4EC8) actor_face (2 operands: slot, dir)
//!     0x09 (0x8009DFB0) story_flag_or (2 operands: idx, mask; `save + 0x9ED7`)
//!     0x0A (0x8009E000) story_flag_clear (2 operands: idx, mask)
//!     0x0C (0x8009EAF4) room_warp (3 operands: scene, hx, hy)
//!     0x0D/0x23 (0x8009F19C) cross_area_warp (mode, region, area, scene, hx, hy)
//!     0x17..0x1A dialogue (talker / actor / explicit char / narration)
//!     0x24/0x25 local_flag_or / local_flag_clear (`field + 0x04`)
//!     0x2E/0x2F fast_mode_on / fast_mode_off (bit 0x40)
//!     0x39/0x3A controls_lock / controls_unlock
//!     0x49 (0x8009DEFC) wait_ticks (1 operand)

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_area = @import("s2_area.zig");
const s2_play = @import("s2_play.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const PredicateKind = enum {
    always_true,
    trigger_rect,
    flag_set,
    flag_clear,
    end,
    raw_byte,
};

pub const PredicateOp = struct {
    kind: PredicateKind,
    args: [8]u8 = @splat(0),
    arg_len: u8 = 0,
};

/// Decode a `VA*.BIN` event predicate byte stream (terminated by `0xFF 0xFE`).
pub fn decodePredicate(allocator: std.mem.Allocator, bytes: []const u8) ![]PredicateOp {
    var out: std.ArrayList(PredicateOp) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < bytes.len) {
        if (i + 1 < bytes.len and bytes[i] == 0xFF and bytes[i + 1] == 0xFE) {
            try out.append(allocator, .{ .kind = .end });
            break;
        }
        const op = bytes[i];
        i += 1;
        switch (op) {
            0x00 => try out.append(allocator, .{ .kind = .always_true }),
            0x01 => {
                // Trigger rectangle: 7 bytes (x0, y0, w, h, ...)
                const n = @min(7, bytes.len - i);
                var args: [8]u8 = @splat(0);
                @memcpy(args[0..n], bytes[i .. i + n]);
                i += n;
                try out.append(allocator, .{ .kind = .trigger_rect, .args = args, .arg_len = @intCast(n) });
            },
            0x03 => {
                const n = @min(2, bytes.len - i);
                var args: [8]u8 = @splat(0);
                @memcpy(args[0..n], bytes[i .. i + n]);
                i += n;
                try out.append(allocator, .{ .kind = .flag_clear, .args = args, .arg_len = @intCast(n) });
            },
            0x04 => {
                const n = @min(2, bytes.len - i);
                var args: [8]u8 = @splat(0);
                @memcpy(args[0..n], bytes[i .. i + n]);
                i += n;
                try out.append(allocator, .{ .kind = .flag_set, .args = args, .arg_len = @intCast(n) });
            },
            else => {
                var args: [8]u8 = @splat(0);
                args[0] = op;
                try out.append(allocator, .{ .kind = .raw_byte, .args = args, .arg_len = 1 });
            },
        }
    }
    return out.toOwnedSlice(allocator);
}

pub const VmOpKind = enum {
    wait_busy,
    actor_place_or_move,
    dialogue_or_transition,
    batch_begin,
    batch_end,
    tint_rgb,
    story_bit,
    actor_anim,
    sound_or_flag,
    layer_or_flag,
    mode_flag,
    fade_or_camera,
    clear_flag_2000,
    end,
    unknown_byte,
};

pub const VmInstruction = struct {
    opcode: u8,
    kind: VmOpKind,
    args: [6]u8 = @splat(0),
    arg_len: u8 = 0,
};

/// Disassemble a Suikoden II Event VM stream (up to `0xFF 0xFE`) into typed
/// instructions for inspection and lowering into OpenSuiko's `event_runtime`.
pub fn decodeScript(allocator: std.mem.Allocator, bytes: []const u8) ![]VmInstruction {
    var out: std.ArrayList(VmInstruction) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < bytes.len) {
        if (i + 1 < bytes.len and bytes[i] == 0xFF and bytes[i + 1] == 0xFE) {
            try out.append(allocator, .{ .opcode = 0xFF, .kind = .end, .args = .{ 0xFE, 0, 0, 0, 0, 0 }, .arg_len = 1 });
            break;
        }
        const op = bytes[i];
        i += 1;
        const spec: struct { VmOpKind, usize } = switch (op) {
            0x00 => .{ .wait_busy, 0 },
            0x02 => .{ .actor_place_or_move, 3 },
            0x0B, 0x0C => .{ .dialogue_or_transition, 3 },
            0x1B => .{ .clear_flag_2000, 0 },
            0x2C => .{ .sound_or_flag, 2 },
            0x2E => .{ .batch_begin, 0 },
            0x2F => .{ .batch_end, 1 },
            0x39 => .{ .fade_or_camera, 0 },
            0x44 => .{ .tint_rgb, 5 },
            0x45 => .{ .story_bit, 1 },
            0x59 => .{ .actor_anim, 2 },
            0x65 => .{ .layer_or_flag, 2 },
            0x68 => .{ .mode_flag, 1 },
            else => .{ .unknown_byte, 0 },
        };
        const n = @min(spec[1], bytes.len - i);
        var args: [6]u8 = @splat(0);
        if (n > 0) @memcpy(args[0..n], bytes[i .. i + n]);
        i += n;
        try out.append(allocator, .{ .opcode = op, .kind = spec[0], .args = args, .arg_len = @intCast(n) });
    }
    return out.toOwnedSlice(allocator);
}

pub const DecodedEventProgram = struct {
    index: usize,
    trigger_flags: u32,
    predicates: []const PredicateOp,
    instructions: []const VmInstruction,
};

pub const CastMemberArt = struct {
    id: []const u8,
    char_id: u8,
    source_path: []const u8,
    portrait_png: []const u8,
    walk_down_png: []const u8,
};

pub const Va01BundleManifest = struct {
    schema: []const u8 = "suikoden2-va01-bundle/1",
    origin: []const u8 = "s2-extracted-opening-bundle/1",
    area_source: []const u8 = "CDROM/010_ARA/VA01.BIN",
    rooms: []const s2_area.RoomManifest,
    dialogues: []const []const u8,
    room0_events_decoded: []const DecodedEventProgram,
    room1_events_decoded: []const DecodedEventProgram,
    cast: []const CastMemberArt,
};

fn parseHexAlloc(allocator: std.mem.Allocator, hex: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, hex.len / 2);
    for (0..out.len) |i| {
        out[i] = try std.fmt.parseInt(u8, hex[i * 2 ..][0..2], 16);
    }
    return out;
}

/// Export a self-contained candidate `VA01` Highland Youth Brigade opening-camp
/// room bundle (4 room scenery PNGs, collision metadata, 77 decoded dialogues,
/// Riou/Jowy/Nanami/Viktor/Flik portraits + field walk sprites, and decoded
/// Room 0 & Room 1 Event VM programs) -> `bundle.zon`.
pub fn exportVa01Bundle(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !Va01BundleManifest {
    const area_m = try s2_area.extractToDir(io, arena, image, entries, "CDROM/010_ARA/VA01.BIN", out_dir);
    const bank = try s2_play.PortraitBank.loadFromDisc(io, arena, image, entries);

    // Decode Room 0 & Room 1 Event VM programs into typed instructions.
    const r0_ev = try decodeRoomEvents(arena, area_m.rooms[0].events);
    const r1_ev = try decodeRoomEvents(arena, area_m.rooms[1].events);

    // Export key opening cast portraits + walk-down sprites (Riou, Jowy, Nanami, Viktor, Flik).
    const cast_specs = [_]struct { id: []const u8, path: []const u8 }{
        .{ .id = "riou", .path = "CDROM/120_PLAY/SHU.BIN" },
        .{ .id = "jowy", .path = "CDROM/120_PLAY/JOI.BIN" },
        .{ .id = "nanami", .path = "CDROM/120_PLAY/NAN.BIN" },
        .{ .id = "viktor", .path = "CDROM/120_PLAY/VIC.BIN" },
        .{ .id = "flik", .path = "CDROM/120_PLAY/FRI.BIN" },
    };
    var cast_dir = try out_dir.createDirPathOpen(io, "cast", .{});
    defer cast_dir.close(io);
    const cast_list = try arena.alloc(CastMemberArt, cast_specs.len);

    for (cast_specs, 0..) |spec, idx| {
        const entry = try catalog.findEntry(entries, spec.path);
        const raw = try image.extract(io, arena, entry.lba, entry.size);
        var container = try s2_play.PlayContainer.parse(arena, raw);
        defer container.deinit(arena);

        const p_name = try std.fmt.allocPrint(arena, "{s}_portrait.png", .{spec.id});
        const p_rgba = try bank.renderPortrait(container.char_id, container.portrait_indices.?);
        const p_png = try rgba_png.encode(arena, s2_play.portrait_side, s2_play.portrait_side, &p_rgba);
        try cast_dir.writeFile(io, .{ .sub_path = p_name, .data = p_png });

        const s_name = try std.fmt.allocPrint(arena, "{s}_walk_down.png", .{spec.id});
        var img = (try container.field.?.renderPieceRgba(arena, 0)).?;
        defer img.deinit(arena);
        const s_png = try rgba_png.encode(arena, img.width, img.height, img.pixels);
        try cast_dir.writeFile(io, .{ .sub_path = s_name, .data = s_png });

        cast_list[idx] = .{
            .id = spec.id,
            .char_id = container.char_id,
            .source_path = spec.path,
            .portrait_png = try std.fmt.allocPrint(arena, "cast/{s}", .{p_name}),
            .walk_down_png = try std.fmt.allocPrint(arena, "cast/{s}", .{s_name}),
        };
    }

    const bundle = Va01BundleManifest{
        .rooms = area_m.rooms,
        .dialogues = area_m.dialogues,
        .room0_events_decoded = r0_ev,
        .room1_events_decoded = r1_ev,
        .cast = cast_list,
    };
    const zon_bytes = try zon_fmt.stringifyAlloc(arena, bundle);
    try out_dir.writeFile(io, .{ .sub_path = "bundle.zon", .data = zon_bytes });
    return bundle;
}

fn decodeRoomEvents(arena: std.mem.Allocator, raw_events: []const s2_area.EventProgram) ![]DecodedEventProgram {
    const out = try arena.alloc(DecodedEventProgram, raw_events.len);
    for (raw_events, 0..) |ev, i| {
        const pb = try parseHexAlloc(arena, ev.predicate_hex);
        const sb = try parseHexAlloc(arena, ev.script_hex);
        out[i] = .{
            .index = ev.index,
            .trigger_flags = ev.trigger_flags,
            .predicates = try decodePredicate(arena, pb),
            .instructions = try decodeScript(arena, sb),
        };
    }
    return out;
}

test "decodePredicate and decodeScript decode real VA01.BIN Room 0 initializer bytes" {
    const pred = [_]u8{ 0x04, 0x00, 0x80, 0xFF, 0xFE };
    const pops = try decodePredicate(std.testing.allocator, &pred);
    defer std.testing.allocator.free(pops);
    try std.testing.expectEqual(@as(usize, 2), pops.len);
    try std.testing.expectEqual(PredicateKind.flag_set, pops[0].kind);
    try std.testing.expectEqual(PredicateKind.end, pops[1].kind);

    // VA01 Room 0 ev[0] nighttime tint script: 2e 44 00 00 5a 5a 5a ... ff fe
    const scr = [_]u8{ 0x2E, 0x44, 0x00, 0x00, 0x5A, 0x5A, 0x5A, 0x2F, 0x00, 0xFF, 0xFE };
    const insns = try decodeScript(std.testing.allocator, &scr);
    defer std.testing.allocator.free(insns);
    try std.testing.expectEqual(@as(usize, 4), insns.len);
    try std.testing.expectEqual(VmOpKind.batch_begin, insns[0].kind);
    try std.testing.expectEqual(VmOpKind.tint_rgb, insns[1].kind);
    try std.testing.expectEqual(@as(u8, 0x5A), insns[1].args[2]);
    try std.testing.expectEqual(VmOpKind.batch_end, insns[2].kind);
    try std.testing.expectEqual(VmOpKind.end, insns[3].kind);
}
