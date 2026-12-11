//! Prepare each spell's scene input in the same order as its atlas entries.
const std = @import("std");
const atlas = @import("atlas.zig");
const fx = @import("scene_tools.zig");
const packet = @import("packet.zig");
const ps1 = @import("../ps1_release.zig");
const spell_bindings = @import("../spell_bindings.zig");
const spell_resources = @import("../spell_resources.zig");

pub const Banks = struct {
    inputs: [33]fx.SpellInput,
    entries: []packet.SceneEntry,
    pieces: []const []const u16,
    section1: []const usize,
    section6: []const usize,
    section7: []const usize,
    beauty_wave_rows: [64]u16,
};

pub fn prepare(arena: std.mem.Allocator, main_body: []const u8, archive: *const spell_resources.Archive, names: []const ?[]const u8, packer: *atlas.SpellAtlasPacker) !Banks {
    return prepareForLayout(arena, main_body, archive, names, packer, .reference);
}

pub fn prepareForLayout(arena: std.mem.Allocator, main_body: []const u8, archive: *const spell_resources.Archive, names: []const ?[]const u8, packer: *atlas.SpellAtlasPacker, layout: ps1.MainLayout) !Banks {
    const compiled_spells = try spell_bindings.compileForLayout(arena, main_body, layout);
    const palette_blob = archive.packed_palette.bytes;
    var pieces_list: std.ArrayList([]const u16) = .empty;
    var sec1_map: []const usize = &.{};
    var sec6_map: []const usize = &.{};
    var sec6_before_28: []const usize = &.{};
    var sec7_map: []const usize = &.{};
    var beauty_wave_rows: [64]u16 = undefined;
    var inputs: [33]fx.SpellInput = undefined;
    const entries = try arena.alloc(packet.SceneEntry, inputs.len);
    for (0..33) |idx| {
        const sid = compiled_spells[idx].primarySection();
        const sec = archive.sections[sid];
        const name = names[idx] orelse return error.MissingSpellName;

        const mapping = try arena.alloc(usize, sec.pieces.len);
        for (sec.pieces, 0..) |piece, pi| {
            const members = try arena.alloc(u16, piece.entries.len);
            for (piece.entries, 0..) |en, ei| {
                const img = try archive.crop(arena, sid, en);
                const dx, const dy = piece.placement(en);
                members[ei] = try packer.addDedupSpellEntry(img, dx, dy);
            }
            mapping[pi] = pieces_list.items.len;
            try pieces_list.append(arena, members);
        }
        var input = fx.SpellInput{
            .native = @intCast(idx + 1),
            .initializer = if (layout.id == .japan_1_1) compiled_spells[idx].initializer else compiled_spells[idx].initializer - layout.battle_code_shift,
            .section_id = sid,
            .section = sec,
            .mapping = mapping,
            .aux6_section = archive.sections[6],
            .aux6_mapping = &.{},
        };
        if (sid == 1) sec1_map = mapping;
        if (sid == 6) {
            sec6_map = mapping;
            if (idx < 27) sec6_before_28 = mapping;
        }
        if (sid == 7) sec7_map = mapping;

        if (idx + 1 == 8) {
            const eid = pieces_list.items[mapping[4]][0];
            input.charm_entry_id = eid;
            const im = packer.entries.items(.image)[eid];
            const rgba = try arena.alloc([4]u16, im.width * im.height);
            for (0..rgba.len) |pi| {
                rgba[pi] = .{ im.pixels[pi][0], im.pixels[pi][1], im.pixels[pi][2], im.pixels[pi][3] };
            }
            input.charm_rgba = rgba;
            input.charm_raw_page = sec.pages[8].bytes;
        }

        // native 10 (Fog) & 13 (Wind of Sleep): append 64 strips of 96x1 from sec 3 blob 8
        if (idx + 1 == 10 or idx + 1 == 13) {
            const page8 = archive.sections[3].pages[8].bytes;
            const strip_entry = spell_resources.Entry{
                .source_offset = 0,
                .bytes = .{ 0, 0, 8, 0, 95, 63, 73, 128 },
            };
            const full_wave = try spell_resources.cropIndexed4(arena, page8, palette_blob, strip_entry);
            for (0..64) |y| {
                const row_img = try atlas.cropSubImage(arena, full_wave, 0, @intCast(y), 96, 1);
                beauty_wave_rows[y] = try packer.addRawBitmap(row_img, 0, 0);
            }
            input.wave_rows = beauty_wave_rows;
        }

        // native 6 (Yell) & 7 (Scream): append 2 split 32x57 glyph halves from sec 2 blob 8
        if (idx + 1 == 6 or idx + 1 == 7) {
            const is_group = (idx + 1 == 7);
            const anim_id: usize = if (is_group) 2 else 1;
            const sound_piece = sec.animations[anim_id].frames[0].piece;
            const pal_slot = sec.pieces[sound_piece].entries[0].bytes[6];
            const page8 = sec.pages[8].bytes;
            const g_entry = spell_resources.Entry{
                .source_offset = 0,
                .bytes = .{ 0, 0, 8, if (is_group) 8 else 0, 62, 56, pal_slot, 0 },
            };
            const glyph = try spell_resources.cropIndexed4(arena, page8, palette_blob, g_entry);
            const h0 = try packer.addRawBitmap(try atlas.cropSubImage(arena, glyph, 0, 0, 32, 57), 0, 0);
            const h1 = try packer.addRawBitmap(try atlas.cropSubImage(arena, glyph, 31, 0, 32, 57), 0, 0);
            const sp_triple = [3]u16{ pieces_list.items[mapping[sound_piece]][0], h0, h1 };
            input.sound_split = sp_triple;
        }

        inputs[idx] = input;
        entries[idx] = .{
            .id = try std.fmt.allocPrint(arena, "spell_{d}", .{idx + 1}),
            .name = name,
            .program = null,
            .blocker = "pending_phase_2c_2_3",
        };
    }

    for (&inputs) |*input| input.aux6_mapping = sec6_before_28;
    return .{
        .inputs = inputs,
        .entries = entries,
        .pieces = pieces_list.items,
        .section1 = sec1_map,
        .section6 = sec6_map,
        .section7 = sec7_map,
        .beauty_wave_rows = beauty_wave_rows,
    };
}
