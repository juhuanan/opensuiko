//! Native production audio package compiler -- writes the complete canonical
//! `audio/` directory directly from the original disc (logical + raw
//! MODE2/2352), reusing `audio.zig`, `defeat.zig`, `region.zig`,
//! `battle_sfx.zig`, and `dice_audio.zig` with zero duplicated decoding logic.
//!
//! Each production stage runs inside its own `std.heap.ArenaAllocator` and
//! releases all decoded PCM/WAV buffers immediately after flushing its files
//! to `output_dir`, keeping peak memory well below the ~900 MB total audio
//! footprint.

const std = @import("std");
const audio = @import("audio.zig");
const battle_sfx = @import("battle_sfx.zig");
const defeat = @import("defeat.zig");
const dice_audio = @import("dice_audio.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const region = @import("region.zig");
const zon = @import("zon_fmt.zig");

pub const window_cue_id: u16 = 0x501;
pub const crossing_cue_ids = [_]u16{ 0x501, 0x508, 0x50b, 0x52a, 0x813 };
const dice_bank_request: u16 = 0x4b;
const title_stream_index: u64 = 1;

pub const Error = error{
    AcceptedStagingForbidden,
    InvalidOutputPath,
    UnexpectedWavPath,
    InvalidSoundsManifest,
    MissingWindowCue,
    DuplicateWindowCue,
    MissingCrossingCue,
    DuplicateCrossingCue,
    MissingCommonBanks,
    MissingCueWav,
};

pub const Options = struct {
    /// Optional narrow room-music input (`suikoden-room-music-input/1`, ZON or JSON)
    /// from the room compiler. When null, uses `region.compile` standalone discovery.
    room_map_json: ?[]const u8 = null,
    /// When true, also emits `field.zon` (`suikoden-field-audio/6`), all 8 field WAVs
    /// (including `founding.wav`), and upgrades `sfx/battle_sfx.zon` to `suikoden-battle-sfx/5`
    /// with crossing cues `{0x501, 0x508, 0x50b, 0x52a, 0x813}`.
    include_field: bool = false,
    /// When true, also emits `title.wav` (`.8` index 1 = `DATA/03_SHIRO/TITLE.8`).
    include_title: bool = false,
};

pub const Summary = struct {
    opening_wavs: usize = 0,
    battle_wavs: usize = 0,
    defeat_wavs: usize = 0,
    region_wavs: usize = 0,
    sfx_wavs: usize = 0,
    field_wavs: usize = 0,
    title_wavs: usize = 0,
};

/// Refuse any output path targeting the accepted staging tree (`kit/work/accepted`
/// or its legacy alias `kit/work/assets_zig`) or an empty path.
pub fn validateOutputPath(output_dir: []const u8) Error!void {
    if (output_dir.len == 0) return error.InvalidOutputPath;
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null or
        std.mem.indexOf(u8, output_dir, "kit\\work\\accepted") != null or
        std.mem.indexOf(u8, output_dir, "kit/work/assets_zig") != null or
        std.mem.indexOf(u8, output_dir, "kit\\work\\assets_zig") != null)
    {
        return error.AcceptedStagingForbidden;
    }
}

fn cueIdLessThan(_: void, a: battle_sfx.CueEntry, b: battle_sfx.CueEntry) bool {
    return a.id < b.id;
}

fn isCrossingCue(id: u16) bool {
    for (crossing_cue_ids) |target| {
        if (target == id) return true;
    }
    return false;
}

fn findWavBytes(wavs: []const dice_audio.WavFile, path: []const u8) Error![]const u8 {
    for (wavs) |w| {
        if (std.mem.eql(u8, w.relative_path, path)) return w.bytes;
    }
    return error.MissingCueWav;
}

/// Emit `sfx/battle_sfx.zon` containing only the window cue (`0x501`).
pub fn emitWindowSfxZon(allocator: std.mem.Allocator, sounds: *const dice_audio.SoundsOutput) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    var window_cue: ?battle_sfx.CueEntry = null;
    for (sounds.cues) |cue| {
        if (cue.id == window_cue_id) {
            if (window_cue != null) return error.DuplicateWindowCue;
            window_cue = cue;
        }
    }
    const cue = window_cue orelse return error.MissingWindowCue;

    const ManifestDoc = struct {
        schema: []const u8,
        sample_rate: u32,
        cues: []const battle_sfx.ZonCue,
        status: []const u8,
        unsupported: []const struct { id: u16, reason: []const u8 },
        sources: []const dice_audio.ZonSourceBankMeta,
        overlay: dice_audio.ZonOrigin,
        timing: []const u8,
        box_level: []const u8,
        win_stream_restore: struct {
            start: u32,
            step: u32,
            updates_per_poll: u32,
            target: []const u8,
            source: []const u8,
            scope: []const u8,
        },
        poll_order: struct {
            mode_callback: []const u8,
            draw_submission: []const u8,
            audio_queue: []const u8,
            scope: []const u8,
        },
        bank: []const u8,
        independent_verification: []const u8,
    };
    var doc = try zon.parseFromSliceLeaky(ManifestDoc, a, sounds.manifest, .{});
    const one_cue = [_]battle_sfx.ZonCue{try battle_sfx.cueZon(a, cue)};
    doc.cues = &one_cue;
    return zon.stringifyAlloc(allocator, doc);
}

/// Emit `sfx/battle_sfx.zon` (`suikoden-battle-sfx/5`) with the 5 crossing cues
/// sorted by `id` and the 5 common banks (excluding slot-2 bank `0x4b`).
pub fn emitCrossingSfxZon(allocator: std.mem.Allocator, sounds: *const dice_audio.SoundsOutput) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    var selected: [crossing_cue_ids.len]battle_sfx.CueEntry = undefined;
    var count: usize = 0;
    for (sounds.cues) |cue| {
        if (!isCrossingCue(cue.id)) continue;
        for (selected[0..count]) |existing| {
            if (existing.id == cue.id) return error.DuplicateCrossingCue;
        }
        if (count >= crossing_cue_ids.len) return error.DuplicateCrossingCue;
        selected[count] = cue;
        count += 1;
    }
    if (count != crossing_cue_ids.len) return error.MissingCrossingCue;
    std.mem.sort(battle_sfx.CueEntry, &selected, {}, cueIdLessThan);

    var zon_cues: [crossing_cue_ids.len]battle_sfx.ZonCue = undefined;
    for (selected, &zon_cues) |cue, *dst| dst.* = try battle_sfx.cueZon(a, cue);

    var zon_banks: std.ArrayList(dice_audio.ZonSourceBankMeta) = .empty;
    for (sounds.sources) |bank| {
        if (bank.request == dice_bank_request) continue;
        try zon_banks.append(a, try dice_audio.sourceBankMetaZon(a, bank));
    }
    if (zon_banks.items.len != battle_sfx.bank_requests.len) return error.MissingCommonBanks;

    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-sfx/5",
        .sample_rate = battle_sfx.sample_rate,
        .cues = &zon_cues,
        .sources = zon_banks.items,
        .unsupported = .{},
        .status = "candidate; dry; listening and promotion pending",
    });
}

/// Compile and write the canonical `audio/` tree directly into `output_dir`.
/// Refuses any path containing `kit/work/accepted`.
pub fn compileToDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    raw_image: *disc.Image,
    catalog_bytes: []const u8,
    output_dir: []const u8,
    opts: Options,
) !Summary {
    try validateOutputPath(output_dir);

    // Validate and parse narrow room-music input upfront so malformed JSON
    // fails cleanly before creating directories or decoding large streams.
    var parsed_room_inputs: ?[]region.RoomMusicInput = null;
    defer if (parsed_room_inputs) |inputs| region.freeRoomMusicInput(allocator, inputs);
    if (opts.room_map_json) |room_json| {
        parsed_room_inputs = try region.parseRoomMusicInput(allocator, room_json);
    }

    var root_dir = try std.Io.Dir.cwd().createDirPathOpen(io, output_dir, .{});
    defer root_dir.close(io);

    var summary = Summary{};

    // Stage 1: Opening & battle audio (audio.json, palace/audience.wav,
    // battle.json, battle/boss/victory.wav, battle_provenance.json).
    {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        const audio_out = try audio.compile(io, scratch, image, catalog_bytes);
        try root_dir.writeFile(io, .{ .sub_path = "audio.zon", .data = audio_out.opening_zon });
        try root_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = audio_out.battle_zon });
        try root_dir.writeFile(io, .{ .sub_path = "battle_provenance.zon", .data = audio_out.battle_provenance });
        for (audio_out.wavs) |wav| {
            if (std.mem.startsWith(u8, wav.relative_path, "opening/")) {
                try root_dir.writeFile(io, .{
                    .sub_path = wav.relative_path["opening/".len..],
                    .data = wav.bytes,
                });
                summary.opening_wavs += 1;
            } else if (std.mem.startsWith(u8, wav.relative_path, "battle/")) {
                try root_dir.writeFile(io, .{
                    .sub_path = wav.relative_path["battle/".len..],
                    .data = wav.bytes,
                });
                summary.battle_wavs += 1;
            } else {
                return error.UnexpectedWavPath;
            }
        }
    }

    // Stage 2: Defeat audio (defeat.json, defeat.wav, defeat_provenance.json).
    {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        const defeat_out = try defeat.compile(io, scratch, image, raw_image, catalog_bytes);
        try root_dir.writeFile(io, .{ .sub_path = "defeat.zon", .data = defeat_out.packet });
        try root_dir.writeFile(io, .{ .sub_path = "defeat.wav", .data = defeat_out.wav });
        try root_dir.writeFile(io, .{ .sub_path = "defeat_provenance.zon", .data = defeat_out.provenance });
        summary.defeat_wavs = 1;
    }

    // Stage 3: Region BGM & Kasios jukebox (region_bgm.json + bgm/track_XX.wav).
    {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        const region_out = if (parsed_room_inputs) |inputs|
            try region.compileWithRoomInput(io, scratch, image, catalog_bytes, inputs)
        else
            try region.compile(io, scratch, image, catalog_bytes);

        if (parsed_room_inputs) |inputs| {
            region.freeRoomMusicInput(allocator, inputs);
            parsed_room_inputs = null;
        }

        try root_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = region_out.manifest });
        var bgm_dir = try root_dir.createDirPathOpen(io, "bgm", .{});
        defer bgm_dir.close(io);
        for (region_out.wavs) |wav| {
            if (!std.mem.startsWith(u8, wav.relative_path, "bgm/")) {
                return error.UnexpectedWavPath;
            }
            try bgm_dir.writeFile(io, .{
                .sub_path = wav.relative_path["bgm/".len..],
                .data = wav.bytes,
            });
            summary.region_wavs += 1;
        }
    }

    // Stage 4: Window or crossing SFX (sfx/battle_sfx.json + sfx/*.wav).
    {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        var sfx_dir = try root_dir.createDirPathOpen(io, "sfx", .{});
        defer sfx_dir.close(io);

        if (!opts.include_field) {
            const sounds = try dice_audio.exportSounds(io, scratch, image, catalog_bytes, &.{window_cue_id});
            const sfx_zon = try emitWindowSfxZon(scratch, &sounds);

            var cue_path: ?[]const u8 = null;
            for (sounds.cues) |cue| {
                if (cue.id == window_cue_id) {
                    cue_path = cue.path;
                    break;
                }
            }
            const path = cue_path orelse return error.MissingWindowCue;
            const wav_bytes = try findWavBytes(sounds.wavs, path);
            try sfx_dir.writeFile(io, .{ .sub_path = path, .data = wav_bytes });
            try sfx_dir.writeFile(io, .{ .sub_path = "battle_sfx.zon", .data = sfx_zon });
            summary.sfx_wavs = 1;
        } else {
            const sounds = try dice_audio.exportSounds(io, scratch, image, catalog_bytes, &crossing_cue_ids);
            const sfx_zon = try emitCrossingSfxZon(scratch, &sounds);

            for (sounds.cues) |cue| {
                if (!isCrossingCue(cue.id)) continue;
                const wav_bytes = try findWavBytes(sounds.wavs, cue.path);
                try sfx_dir.writeFile(io, .{ .sub_path = cue.path, .data = wav_bytes });
                summary.sfx_wavs += 1;
            }
            try sfx_dir.writeFile(io, .{ .sub_path = "battle_sfx.zon", .data = sfx_zon });
        }
    }

    // Stage 5 (optional): Field audio bundle (field.zon + 8 WAVs incl. founding.wav).
    if (opts.include_field) {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        const field_out = try dice_audio.compileFieldAudio(io, scratch, image, raw_image, catalog_bytes);
        try root_dir.writeFile(io, .{ .sub_path = "field.zon", .data = field_out.field_zon });
        for (field_out.wavs) |wav| {
            try root_dir.writeFile(io, .{ .sub_path = wav.relative_path, .data = wav.bytes });
            summary.field_wavs += 1;
        }
    }

    // Stage 6 (optional): Title screen stream (title.wav = .8 index 1 / TITLE.8).
    if (opts.include_title) {
        var stage = std.heap.ArenaAllocator.init(allocator);
        defer stage.deinit();
        const scratch = stage.allocator();

        const body = try items.mainBody(io, scratch, image);
        const rows = try audio.resources(scratch, body, catalog_bytes);
        const row = try audio.rowByIndex(rows, title_stream_index);
        const exported = try audio.exportResource(io, scratch, image, "title", row);
        try root_dir.writeFile(io, .{ .sub_path = exported.track.path, .data = exported.wav_bytes });
        summary.title_wavs = 1;
    }

    return summary;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

fn readRepoFileForTest(io: std.Io, allocator: std.mem.Allocator, rel_path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(
        io,
        rel_path,
        allocator,
        .limited(4 * 1024 * 1024),
    ) catch blk: {
        const parent_path = try std.fmt.allocPrint(allocator, "../{s}", .{rel_path});
        defer allocator.free(parent_path);
        break :blk std.Io.Dir.cwd().readFileAlloc(
            io,
            parent_path,
            allocator,
            .limited(4 * 1024 * 1024),
        );
    };
}

test "validateOutputPath and compileToDir reject kit/work/accepted paths" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    try std.testing.expectError(error.InvalidOutputPath, validateOutputPath(""));
    try std.testing.expectError(error.AcceptedStagingForbidden, validateOutputPath("kit/work/accepted"));
    try std.testing.expectError(error.AcceptedStagingForbidden, validateOutputPath("kit/work/accepted/audio"));
    try std.testing.expectError(error.AcceptedStagingForbidden, validateOutputPath("/tmp/repo/kit/work/accepted/audio"));
    try std.testing.expectError(error.AcceptedStagingForbidden, validateOutputPath("../kit/work/accepted/audio"));
    try std.testing.expectError(error.AcceptedStagingForbidden, validateOutputPath("kit/work/assets_zig/audio"));

    try validateOutputPath("kit/work/build/canonical/audio");
    try validateOutputPath("/tmp/suikoden-audio-candidate");

    // compileToDir must enforce the guard before touching the disc image or filesystem.
    var dummy_image: disc.Image = undefined;
    var dummy_raw: disc.Image = undefined;
    try std.testing.expectError(
        error.AcceptedStagingForbidden,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/accepted/audio", .{}),
    );
    try std.testing.expectError(
        error.AcceptedStagingForbidden,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "../kit/work/accepted/canonical/audio", .{
            .include_field = true,
            .include_title = true,
        }),
    );
}

test "compileToDir validates bad room_map_json cleanly before touching disc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var dummy_image: disc.Image = undefined;
    var dummy_raw: disc.Image = undefined;

    // Syntax error in JSON.
    const bad_syntax = compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/scratch/unused-audio-test", .{
        .room_map_json = "{not valid json",
    });
    try std.testing.expect(std.meta.isError(bad_syntax));

    // Wrong schema version.
    try std.testing.expectError(
        error.InvalidRoomMusicInputSchema,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/scratch/unused-audio-test", .{
            .room_map_json = "{\"schema\":\"suikoden-room-music-input/99\",\"rooms\":[]}",
        }),
    );

    // Missing rooms field.
    try std.testing.expectError(
        error.InvalidRoomMusicInput,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/scratch/unused-audio-test", .{
            .room_map_json = "{\"schema\":\"suikoden-room-music-input/1\"}",
        }),
    );

    // Malformed room identifier.
    try std.testing.expectError(
        error.InvalidRoomId,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/scratch/unused-audio-test", .{
            .room_map_json = "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"not_a_room\"}]}",
        }),
    );

    // Out-of-range music selector byte.
    try std.testing.expectError(
        error.InvalidMusicSelector,
        compileToDir(io, allocator, &dummy_image, &dummy_raw, "[]", "kit/work/scratch/unused-audio-test", .{
            .room_map_json = "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2_room_0\",\"music_selectors\":[300]}]}",
        }),
    );
}

test "emitWindowSfxZon emits suikoden-battle-sfx/4 with only 0x501 cue on live disc" {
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

    const catalog_bytes = readRepoFileForTest(io, allocator, "kit/data/catalogs/extracted/iso_files.json") catch return;
    defer allocator.free(catalog_bytes);

    var sounds = try dice_audio.exportSounds(io, allocator, &image, catalog_bytes, &.{window_cue_id});
    defer sounds.deinit(allocator);

    const window_zon = try emitWindowSfxZon(allocator, &sounds);
    defer allocator.free(window_zon);

    try std.testing.expect(std.mem.indexOf(u8, window_zon, ".schema = \"suikoden-battle-sfx/4\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, window_zon, ".id = 1281") != null);
}

test "emitCrossingSfxZon emits suikoden-battle-sfx/5 with 5 crossing cues and 5 common banks on live disc" {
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

    const catalog_bytes = readRepoFileForTest(io, allocator, "kit/data/catalogs/extracted/iso_files.json") catch return;
    defer allocator.free(catalog_bytes);

    var sounds = try dice_audio.exportSounds(io, allocator, &image, catalog_bytes, &crossing_cue_ids);
    defer sounds.deinit(allocator);

    const crossing_zon = try emitCrossingSfxZon(allocator, &sounds);
    defer allocator.free(crossing_zon);

    const parsed = try zon.parseFromSlice(struct {
        schema: []const u8,
        sample_rate: u32,
        cues: []const battle_sfx.ZonCue,
        sources: []const dice_audio.ZonSourceBankMeta,
        unsupported: []const struct { id: u16, reason: []const u8 },
        status: []const u8,
    }, allocator, crossing_zon, .{});
    defer parsed.deinit();

    try std.testing.expectEqualStrings("suikoden-battle-sfx/5", parsed.value.schema);
    try std.testing.expectEqual(@as(u32, 44100), parsed.value.sample_rate);
    try std.testing.expectEqualStrings("candidate; dry; listening and promotion pending", parsed.value.status);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.unsupported.len);
    try std.testing.expectEqual(crossing_cue_ids.len, parsed.value.cues.len);
    for (crossing_cue_ids, parsed.value.cues) |want_id, cue| {
        try std.testing.expectEqual(want_id, cue.id);
    }
    try std.testing.expectEqual(battle_sfx.bank_requests.len, parsed.value.sources.len);
    for (battle_sfx.bank_requests, parsed.value.sources) |want_req, bank| {
        try std.testing.expectEqual(want_req, bank.request);
    }
}
