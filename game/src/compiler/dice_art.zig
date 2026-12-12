//! Build dice presentation from the qualified model witness and pinned disc pixels.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const png = @import("rgba_png.zig");
const portrait = @import("portrait_art.zig");
const ps1 = @import("ps1_release.zig");
const rgba = @import("ui_pixels.zig").rgba;
const japanese_text = @import("japanese_text.zig");
const text = @import("text.zig");
const model = @import("dice_presentation");
const zon = @import("zon_fmt.zig");

const jp_vb2_base: u32 = 0x80010000;
const jp_dice_text_table_off: usize = 0x52D94;
const pal_dice_text_table_off: usize = 0x53BA0;

fn decodePalDiceMessage(a: std.mem.Allocator, vb2: []const u8, index: usize, id: []const u8) !@FieldType(@FieldType(model.Packet, "entry_messages"), "rules_question") {
    const ptr_off = pal_dice_text_table_off + index * 4;
    if (ptr_off + 4 > vb2.len) return error.InvalidDiceSourceSpan;
    const va = std.mem.readInt(u32, vb2[ptr_off..][0..4], .little);
    if (va < jp_vb2_base or va - jp_vb2_base >= vb2.len) return error.InvalidDiceSourceSpan;
    const Token = std.meta.Child(@FieldType(@FieldType(@FieldType(model.Packet, "entry_messages"), "rules_question"), "tokens"));
    var out: std.ArrayList(Token) = .empty;
    var cursor: usize = @intCast(va - jp_vb2_base);
    while (cursor < vb2.len) {
        const code = vb2[cursor];
        cursor += 1;
        if (code == 0) break;
        if (code == 1 or code == 3) {
            try out.append(a, .{ .kind = .newline });
        } else if (code == 2) {
            try out.append(a, .{ .kind = .page });
        } else if (code == 4 or code == 5) {
            if (cursor < vb2.len) cursor += 1;
        } else if (code == 6) {
            if (cursor >= vb2.len) return error.InvalidDiceSourceSpan;
            const kind = vb2[cursor];
            cursor += 1;
            if (kind == 0) try out.append(a, .{ .kind = .player_name }) else return error.InvalidDiceSourceSpan;
        } else if (code == 0x51) {
            continue;
        } else {
            const decoded = try text.decodeText(a, &.{ code, 0 }, 0);
            var it = (try std.unicode.Utf8View.init(decoded)).iterator();
            while (it.nextCodepointSlice()) |ch| try out.append(a, .{ .kind = .glyph, .text = ch });
        }
    }
    return .{ .id = id, .tokens = try out.toOwnedSlice(a) };
}

fn decodeJapanDiceMessage(a: std.mem.Allocator, vb2: []const u8, index: usize, id: []const u8) !@FieldType(@FieldType(model.Packet, "entry_messages"), "rules_question") {
    const tbl_off: usize = if (vb2.len == 343348) 0x52D68 else jp_dice_text_table_off;
    const ptr_off = tbl_off + index * 4;
    if (ptr_off + 4 > vb2.len) return error.InvalidDiceSourceSpan;
    const va = std.mem.readInt(u32, vb2[ptr_off..][0..4], .little);
    if (va < jp_vb2_base or va - jp_vb2_base >= vb2.len) return error.InvalidDiceSourceSpan;
    const raw_tokens = try japanese_text.decodeEventDialogue(a, vb2[@intCast(va - jp_vb2_base)..]);
    const Token = std.meta.Child(@FieldType(@FieldType(@FieldType(model.Packet, "entry_messages"), "rules_question"), "tokens"));
    var out: std.ArrayList(Token) = .empty;
    for (raw_tokens) |unit| switch (unit) {
        .text => |bytes| {
            var it = (try std.unicode.Utf8View.init(try a.dupe(u8, bytes))).iterator();
            while (it.nextCodepointSlice()) |ch| try out.append(a, .{ .kind = .glyph, .text = ch });
        },
        .newline => try out.append(a, .{ .kind = .newline }),
        .page => try out.append(a, .{ .kind = .page }),
        .player_name => try out.append(a, .{ .kind = .player_name }),
        else => return error.InvalidDiceSourceSpan,
    };
    return .{ .id = id, .tokens = try out.toOwnedSlice(a) };
}

const Origin = struct { file: []const u8, lba: u64, size: u64, sha256: []const u8 };
const PortraitProof = struct {
    role: enum { opponent, hero },
    image_offset: usize,
    compressed_bytes: usize,
    palette_offset: usize,
    plane_sha256: []const u8,
    rgba_sha256: []const u8,
};
pub const Evidence = struct {
    source: Origin,
    main_source: Origin,
    pixels: struct { offset: usize, bytes: usize, width: usize, height: usize, bits_per_pixel: usize },
    palette: struct { offset: usize, entries: usize, format: []const u8 },
    rgba_sha256: []const u8,
    portrait_evidence: struct { hero_source: Origin, images: [2]PortraitProof, rgba_sha256: []const u8 },
};

fn checkDigest(bytes: []const u8, expected: []const u8) !void {
    if (!std.mem.eql(u8, &identity.sha256Hex(bytes), expected)) return error.DiceSourceDigestMismatch;
}

fn extract(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, proof: Origin, release: ps1.Id) ![]const u8 {
    const extent = try catalog.findEntry(entries, proof.file);
    if ((release == .north_america_1_1 and proof.lba != 0 and extent.lba != proof.lba) or extent.size != proof.size) return error.InvalidDiceSourceExtent;
    const bytes = try image.extract(io, allocator, extent.lba, extent.size);
    try checkDigest(bytes, proof.sha256);
    return bytes;
}

fn span(raw: []const u8, offset: usize, length: usize) ![]const u8 {
    if (offset > raw.len or length > raw.len - offset) return error.InvalidDiceSourceSpan;
    return raw[offset..][0..length];
}

pub fn compile(io: std.Io, a: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, witness: []const u8, output: std.Io.Dir) !void {
    const proof = try zon.parseFromSliceLeaky(Evidence, a, witness, .{ .ignore_unknown_fields = true });
    const parsed = try model.load(a, witness);
    defer parsed.deinit();
    const profile = try ps1.identify(io, a, image, entries);
    _ = try ps1.MainLayout.forRelease(profile.id);
    const jp = profile.id.isJapanese();
    const pal_tr = text.active_pal_translation;
    const vb2_origin: Origin = if (profile.id == .japan_original) .{
        .file = proof.source.file,
        .lba = 0,
        .size = 343348,
        .sha256 = "d541880bcef0f085a6ffd1baa8097decf643c98b9a18612796b48fc5ded588ba",
    } else if (jp) .{
        .file = proof.source.file,
        .lba = 0,
        .size = 343476,
        .sha256 = "a70b0f9bbf63d6639aa9dc6b438b13b9797e44c49434bfdc69ad368ef9632fe1",
    } else if (pal_tr) |tr| .{
        .file = proof.source.file,
        .lba = 0,
        .size = 347104,
        .sha256 = switch (tr) {
            .german => "9780206831ca422d569fc38b4e09a048c43493d263fed31288ad85742fcfcbd5",
            .spanish => "86ddd60bdd349039857ef217f5939cbb1f939cc5406dca5a72437a932a334375",
            .french => "fa3ccb588c0f0fc2eab0c0a60f732c0c70503a1ebd694748f04c44521eb8c939",
            .italian => "2654d597a92cc788d210620b45a09f442ab399cc33e61e461d7cb5520ca2f30e",
            .indonesian => "274e6a77e680bb2c6916b895079cb277dab1ef8175755abb430a4adbf985d406",
        },
    } else proof.source;
    const shu_origin: Origin = if (jp) .{
        .file = proof.portrait_evidence.hero_source.file,
        .lba = 0,
        .size = 17332,
        .sha256 = "4ee3eb5d5114718c72ee0f8cd93d82e3bb69fe9ff0b38660319469bffb502fb3",
    } else proof.portrait_evidence.hero_source;
    const vb2 = try extract(io, a, image, entries, vb2_origin, profile.id);
    if (profile.id == .north_america_1_1 and pal_tr == null) {
        _ = try extract(io, a, image, entries, proof.main_source, profile.id);
    }
    const shu = try extract(io, a, image, entries, shu_origin, profile.id);
    if (proof.pixels.bytes != 4096 or proof.pixels.width != 128 or proof.pixels.height != 64 or proof.pixels.bits_per_pixel != 4 or
        proof.palette.entries != 16 or !std.mem.eql(u8, proof.palette.format, "rgb555")) return error.InvalidDiceSourceSpan;
    const plane = try span(vb2, switch (profile.id) {
        .japan_1_1 => 0x49d7c,
        .japan_original => 0x49d50,
        else => proof.pixels.offset,
    }, 4096);
    const palette = try span(vb2, switch (profile.id) {
        .japan_1_1 => 0x4bd7c,
        .japan_original => 0x4bd50,
        else => proof.palette.offset,
    }, 32);
    var colors: [16]png.Pixel = undefined;
    for (&colors, 0..) |*color, i| {
        const word = std.mem.readInt(u16, palette[i * 2 ..][0..2], .little);
        if ((word == 0) != (i == 0)) return error.InvalidDicePalette;
        color.* = rgba(word, .binary);
    }
    var faces: [96 * 16]png.Pixel = undefined;
    for (&faces, 0..) |*pixel, i| {
        const x = i % 96;
        const packed_byte = plane[i / 96 * 64 + x / 2];
        pixel.* = colors[(packed_byte >> @as(u3, @intCast(4 * (x & 1)))) & 15];
    }
    try checkDigest(std.mem.sliceAsBytes(&faces), proof.rgba_sha256);
    var portraits: [128 * 64]png.Pixel = undefined;
    for (proof.portrait_evidence.images, [_][]const u8{ vb2, shu }, 0..) |pin, raw, i| {
        if (@backingInt(pin.role) != i) return error.InvalidDicePortraitOrder;
        const img_off = if (pin.role == .opponent) switch (profile.id) {
            .japan_1_1 => @as(usize, 0x3952c),
            .japan_original => @as(usize, 0x39500),
            else => pin.image_offset,
        } else pin.image_offset;
        const pal_off = if (pin.role == .opponent) switch (profile.id) {
            .japan_1_1 => @as(usize, 0x4404c),
            .japan_original => @as(usize, 0x44020),
            else => pin.palette_offset,
        } else pin.palette_offset;
        const image_data = try portrait.decodePayload(a, raw, img_off, pal_off);
        if (image_data.compressed_bytes != pin.compressed_bytes) return error.InvalidDicePortraitSize;
        try checkDigest(image_data.indices, pin.plane_sha256);
        const pixels = image_data.pixels();
        try checkDigest(std.mem.sliceAsBytes(&pixels), pin.rgba_sha256);
        for (0..64) |y| @memcpy(portraits[y * 128 + i * 64 ..][0..64], pixels[y * 64 ..][0..64]);
    }
    try checkDigest(std.mem.sliceAsBytes(&portraits), proof.portrait_evidence.rgba_sha256);
    var value = parsed.value;
    if (jp) {
        value.entry_messages.rules_question = try decodeJapanDiceMessage(a, vb2, 24, value.entry_messages.rules_question.id);
        value.entry_messages.rules = try decodeJapanDiceMessage(a, vb2, 31, value.entry_messages.rules.id);
        value.entry_messages.fixed_notice = try decodeJapanDiceMessage(a, vb2, 32, value.entry_messages.fixed_notice.id);
        for (&value.result_messages.player_hands, 0..) |*slot, i| {
            slot.* = try decodeJapanDiceMessage(a, vb2, i, slot.id);
        }
        for (&value.result_messages.dealer_hands, 0..) |*slot, i| {
            slot.* = try decodeJapanDiceMessage(a, vb2, 6 + i, slot.id);
        }
        value.result_messages.escaped = try decodeJapanDiceMessage(a, vb2, 12, value.result_messages.escaped.id);
        value.result_messages.straight_receive = try decodeJapanDiceMessage(a, vb2, 13, value.result_messages.straight_receive.id);
        value.result_messages.straight_pay = try decodeJapanDiceMessage(a, vb2, 14, value.result_messages.straight_pay.id);
        value.result_messages.storm_pay = try decodeJapanDiceMessage(a, vb2, 15, value.result_messages.storm_pay.id);
        value.result_messages.storm_receive = try decodeJapanDiceMessage(a, vb2, 16, value.result_messages.storm_receive.id);
        value.result_messages.zero_score = try decodeJapanDiceMessage(a, vb2, 17, value.result_messages.zero_score.id);
        value.result_messages.player_turn = try decodeJapanDiceMessage(a, vb2, 18, value.result_messages.player_turn.id);
        value.result_messages.dealer_turn = try decodeJapanDiceMessage(a, vb2, 19, value.result_messages.dealer_turn.id);
        value.result_messages.farewell = try decodeJapanDiceMessage(a, vb2, 26, value.result_messages.farewell.id);
        value.result_messages.player_win = try decodeJapanDiceMessage(a, vb2, 27, value.result_messages.player_win.id);
        value.result_messages.dealer_win = try decodeJapanDiceMessage(a, vb2, 28, value.result_messages.dealer_win.id);
        value.result_messages.draw = try decodeJapanDiceMessage(a, vb2, 29, value.result_messages.draw.id);
        value.result_messages.bankrupt = try decodeJapanDiceMessage(a, vb2, 30, value.result_messages.bankrupt.id);
        value.result_messages.tie_notice = try decodeJapanDiceMessage(a, vb2, 34, value.result_messages.tie_notice.id);
        value.result_messages.player_straight_pay = try decodeJapanDiceMessage(a, vb2, 13, value.result_messages.player_straight_pay.id);
        value.result_messages.player_straight_receive = try decodeJapanDiceMessage(a, vb2, 14, value.result_messages.player_straight_receive.id);
    } else if (pal_tr != null) {
        value.entry_messages.rules_question = try decodePalDiceMessage(a, vb2, 24, value.entry_messages.rules_question.id);
        value.entry_messages.rules = try decodePalDiceMessage(a, vb2, 31, value.entry_messages.rules.id);
        value.entry_messages.fixed_notice = try decodePalDiceMessage(a, vb2, 32, value.entry_messages.fixed_notice.id);
        for (&value.result_messages.player_hands, 0..) |*slot, i| {
            slot.* = try decodePalDiceMessage(a, vb2, i, slot.id);
        }
        for (&value.result_messages.dealer_hands, 0..) |*slot, i| {
            slot.* = try decodePalDiceMessage(a, vb2, 6 + i, slot.id);
        }
        value.result_messages.escaped = try decodePalDiceMessage(a, vb2, 12, value.result_messages.escaped.id);
        value.result_messages.straight_receive = try decodePalDiceMessage(a, vb2, 13, value.result_messages.straight_receive.id);
        value.result_messages.straight_pay = try decodePalDiceMessage(a, vb2, 14, value.result_messages.straight_pay.id);
        value.result_messages.storm_pay = try decodePalDiceMessage(a, vb2, 15, value.result_messages.storm_pay.id);
        value.result_messages.storm_receive = try decodePalDiceMessage(a, vb2, 16, value.result_messages.storm_receive.id);
        value.result_messages.zero_score = try decodePalDiceMessage(a, vb2, 17, value.result_messages.zero_score.id);
        value.result_messages.player_turn = try decodePalDiceMessage(a, vb2, 18, value.result_messages.player_turn.id);
        value.result_messages.dealer_turn = try decodePalDiceMessage(a, vb2, 19, value.result_messages.dealer_turn.id);
        value.result_messages.farewell = try decodePalDiceMessage(a, vb2, 26, value.result_messages.farewell.id);
        value.result_messages.player_win = try decodePalDiceMessage(a, vb2, 27, value.result_messages.player_win.id);
        value.result_messages.dealer_win = try decodePalDiceMessage(a, vb2, 28, value.result_messages.dealer_win.id);
        value.result_messages.draw = try decodePalDiceMessage(a, vb2, 29, value.result_messages.draw.id);
        value.result_messages.bankrupt = try decodePalDiceMessage(a, vb2, 30, value.result_messages.bankrupt.id);
        value.result_messages.tie_notice = try decodePalDiceMessage(a, vb2, 34, value.result_messages.tie_notice.id);
        value.result_messages.player_straight_pay = try decodePalDiceMessage(a, vb2, 38, value.result_messages.player_straight_pay.id);
        value.result_messages.player_straight_receive = try decodePalDiceMessage(a, vb2, 39, value.result_messages.player_straight_receive.id);
    }
    const packet = try zon.stringifyDenseAlloc(a, value);
    const checked = try model.load(a, packet);
    defer checked.deinit();
    try output.writeFile(io, .{ .sub_path = "presentation.zon", .data = packet });
    try output.writeFile(io, .{ .sub_path = "faces.png", .data = try png.encode(a, 96, 16, &faces) });
    try output.writeFile(io, .{ .sub_path = "portraits.png", .data = try png.encode(a, 128, 64, &portraits) });
}
