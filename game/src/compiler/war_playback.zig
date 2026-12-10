//! Export the XA and VAB voices used by war separately so the player can mix them.
const std = @import("std");
const disc = @import("disc.zig");
const source = @import("war_source.zig");
const sfx = @import("battle_sfx.zig");
const xa = @import("defeat.zig");
const audio = @import("audio.zig");
const identity = @import("identity.zig");
const zon = @import("zon_fmt.zig");
const sound = @import("war_sound");
const main_base = @import("items.zig").main_base;

pub fn run(init: std.process.Init, args: []const []const u8) !void {
    if (args.len < 1 or args.len > 2) return error.ExpectedNewOutputDirectoryAndOptionalRawDisc;
    const io = init.io;
    var raw = try disc.resolveRaw(.{ .io = io, .allocator = init.gpa, .environ = init.environ_map }, if (args.len == 2) args[1] else null);
    defer {
        raw.close(io);
        init.gpa.free(raw.path);
    }
    const cwd = std.Io.Dir.cwd();
    try cwd.createDir(io, args[0], .default_dir);
    errdefer cwd.deleteTree(io, args[0]) catch {};
    var root = try cwd.openDir(io, args[0], .{});
    defer root.close(io);
    try write(io, init.gpa, &raw, root);
}

pub fn write(io: std.Io, gpa: std.mem.Allocator, raw: *disc.Image, dir: std.Io.Dir) !void {
    var storage: std.heap.ArenaAllocator = .init(gpa);
    defer storage.deinit();
    const allocator = storage.allocator();
    const main_info = try source.mainForLayout(io, allocator, raw);
    const main_body = main_info.body;
    const layout = main_info.layout;
    const overlays = try source.load(io, allocator, raw);
    if (layout.id == .north_america_1_1) {
        for (overlays) |overlay| {
            if (try source.read(u32, overlay.raw, 0x3d8) != 0x0040f809 or
                try source.read(u32, overlay.raw, 0x3dc) != 0x34040305 or
                try source.read(u32, overlay.raw, 0x960) != 0x34040048) return error.WarSoundInitializationChanged;
        }
    }
    const lba = try source.read(u32, main_body, layout.data(0x801655f8) - main_base + 2 * 4);
    if (layout.id == .north_america_1_1 and lba != 183804) return error.WarXaExtentChanged;
    if (lba == 0) return error.WarXaExtentChanged;
    var manifest: sound.Manifest = .{ .xa_lba = lba, .tracks = undefined, .effects = undefined };
    for (std.enums.values(sound.Score), &manifest.tracks) |score, *track| {
        const row = layout.data(0x80164e30) - main_base + @as(usize, @backingInt(score) - 0x300) * 8;
        const packed_channel = try source.read(u8, main_body, row);
        const channel = packed_channel & 15;
        const volume = try source.read(u8, main_body, row + 1);
        const timer = try source.read(u32, main_body, row + 4);
        if (packed_channel >> 4 != 2 or volume > 127 or timer == 0 or timer > 60 * 600) return error.WarXaDescriptorChanged;
        // Use a freeing allocator for the decoder's per-sector buffers.
        const decoded = try xa.decodeXaChannel(io, gpa, raw, .{ .lba = lba, .source_bytes = 97632256, .file_number = 1, .channel = channel });
        defer gpa.free(decoded.pcm);
        defer gpa.free(decoded.selected);
        defer gpa.free(decoded.compressed);
        for (decoded.selected, 0..) |sector, index| if (sector != index * 8 + channel) return error.WarXaInterleaveChanged;
        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(gpa);
        try audio.writeWav(gpa, &wav, 37800, decoded.pcm);
        try dir.writeFile(io, .{ .sub_path = &sound.filename(@backingInt(score)), .data = wav.items });
        track.* = .{ .score = score, .channel = channel, .volume = volume, .restart_ticks = timer, .file = .{
            .frames = @intCast(decoded.pcm.len / 4),
            .sha256 = try allocator.dupe(u8, &identity.sha256Hex(wav.items)),
        } };
    }
    if (layout.id == .north_america_1_1) try sfx.verifyDispatcherPins(main_body, false);
    var common = try sfx.loadBankForLayout(io, allocator, raw, main_body, layout, 0x21, .{});
    defer common.deinit(allocator);
    var war_bank = try sfx.loadBankForLayout(io, allocator, raw, main_body, layout, 0x48, .{});
    defer war_bank.deinit(allocator);
    for (std.enums.values(sound.Cue), &manifest.effects) |cue, *effect| {
        const id = @backingInt(cue);
        const bank = if (id >= 0x59a) &war_bank else &common;
        const banks = (&[1]sfx.LoadedBank{bank.*})[0..];
        var entry = switch (try sfx.resolveForLayout(main_body, layout, id, banks, if (bank == &war_bank) 2 else 0, false)) {
            .ok => |value| value,
            .unsupported => |reason| {
                std.log.err("war cue {x}: {s}", .{ id, reason });
                return error.UnsupportedWarSound;
            },
        };
        const wav = try sfx.renderCueWav(allocator, &entry, banks);
        defer allocator.free(wav);
        defer allocator.free(entry.path);
        try dir.writeFile(io, .{ .sub_path = entry.path, .data = wav });
        effect.* = .{ .cue = cue, .bank = bank.request, .program = entry.program, .note = entry.note, .sample = entry.sample, .file = .{ .frames = entry.frames, .sha256 = try allocator.dupe(u8, &entry.sha256) } };
    }
    try manifest.validate();
    const bytes = try zon.stringifyAlloc(allocator, manifest);
    try dir.writeFile(io, .{ .sub_path = "war.zon", .data = bytes });
}
