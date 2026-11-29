//! Test-only projection of the resource decoder; not a package writer.
const std = @import("std");
const disc = @import("disc.zig");
const resources = @import("spell_resources.zig");
const spell_bindings = @import("spell_bindings.zig");

// US v1.1 location, checked against battle_bin.battle_bin_lba() by the gate.
const lba = 18698;
const size = 91451;

fn sha256(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.ExpectedDiscPath;
    var image = try disc.resolve(.{ .allocator = arena, .io = init.io, .environ = init.environ_map }, args[1]);
    defer image.close(init.io);
    const source = try image.extract(init.io, arena, lba, size);
    const archive = try resources.decode(arena, source);

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    try out.print("source {s} {d} {d} {s}\n", .{ resources.source_path, lba, size, &sha256(source) });
    try out.print("bank {d}\n", .{archive.packed_palette.source_offset});
    for (archive.sections, 0..) |section, index| {
        const tables = section.tables;
        try out.print("section {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
            index,    section.header_offset, section.d_flags, section.initial_slot_base, section.initial_palette_base,
            tables.c, tables.d orelse 0,     tables.e,        tables.f,
        });
        for (section.pages) |page| {
            try out.print("page {d} {d} {s}\n", .{ page.source_offset, page.compressed_len, &sha256(page.bytes) });
        }
        for (section.palettes) |palette| {
            var raw: [64]u8 = undefined;
            for (palette.words, 0..) |value, i| std.mem.writeInt(u16, raw[2 * i ..][0..2], value, .little);
            try out.print("palette {d} {s}\n", .{ palette.source_offset, &std.fmt.bytesToHex(raw, .lower) });
        }
        for (section.pieces) |piece| {
            try out.print("piece {d} {s}\n", .{ piece.source_offset, &std.fmt.bytesToHex(piece.header, .lower) });
            for (piece.entries) |entry| {
                try out.print("entry {d} {s}\n", .{ entry.source_offset, &std.fmt.bytesToHex(entry.bytes, .lower) });
                if (index != 0) {
                    const crop = try archive.crop(init.gpa, index, entry);
                    defer init.gpa.free(crop.pixels);
                    const placement = piece.placement(entry);
                    try out.print("crop {d} {d} {d} {d} {s}\n", .{
                        placement[0], placement[1], crop.width, crop.height, &sha256(std.mem.sliceAsBytes(crop.pixels)),
                    });
                }
            }
        }
        for (section.animations) |animation| {
            try out.print("animation {d} {s}", .{ animation.source_offset, &std.fmt.bytesToHex(animation.header, .lower) });
            for (animation.frames) |frame| try out.print(" {d}:{d}", .{ frame.piece, frame.ticks });
            try out.writeByte('\n');
        }
    }
    const main_lba = 17976;
    const main_size = 757760;
    const main_exe = try image.extract(init.io, arena, main_lba, main_size);
    const body = main_exe[2048..];
    if (!std.mem.eql(u8, main_exe[0..8], "PS-X EXE") or
        std.mem.readInt(u32, main_exe[0x18..0x1c], .little) != 0x800C0800 or
        std.mem.readInt(u32, main_exe[0x1c..0x20], .little) != body.len)
        return error.InvalidMainExe;
    const spells = try spell_bindings.compile(arena, body);
    try out.print("main MAIN.EXE {d} {d} {s}\n", .{ main_lba, main_size, &sha256(body) });
    for (spells) |spell| {
        try out.print("spell {d} {x} {x} {d}", .{ spell.id, spell.initializer, spell.updater, spell.primarySection() });
        for (spell.preparation) |pc| try out.print(" {x}", .{pc});
        try out.writeByte('\n');
        for (spell.bindings) |binding| {
            const section = archive.sections[binding.section];
            const tag: []const u8, const value: ?u8 = switch (binding.resource) {
                .animation => |id| .{ "animation", id },
                .wave_piece => |id| .{ "wave", id },
            };
            const count = if (binding.resource == .animation) section.animations.len else section.pieces.len;
            if (value) |id| {
                if (id >= count) return error.BindingOutsideResourceTable;
            }
            try out.print("binding {x} {d} {s} ", .{ binding.site, binding.section, tag });
            if (value) |id| try out.print("{d}\n", .{id}) else try out.writeAll("unknown\n");
        }
    }
    try out.flush();
}
