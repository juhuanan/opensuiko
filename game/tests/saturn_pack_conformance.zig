//! Runtime conformance tests for Saturn-extracted vendor-neutral engine packs.
//! Validates real generated `audio/dice.zon`, `duel/presentation.zon`,
//! `characters/characters.zon`, and `pack.zon` against the engine's own
//! `audio_route` and `zon_load` parsers when a private candidate pack is
//! present under `kit/work/build/saturn_pack`.
const std = @import("std");
const audio_route = @import("audio_route");
const character_content = @import("character_content");
const growth_content = @import("growth_content");
const zon_load = @import("zon_load");

const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
const DuelFrame = struct {
    rect: Rect,
    ticks: u16,
    x: i32,
    y: i32,
    mirror: bool = false,
    flash: bool = false,
    visible: bool = true,
};
const DuelExchange = struct { id: []const u8, clips: [2][]const DuelFrame };
const DuelScene = struct {
    id: []const u8,
    backdrop: ?Rect = null,
    gauges: ?[2]Rect = null,
    idle: [2][]const DuelFrame,
    defeat: [2][]const DuelFrame,
    exchanges: []const DuelExchange,
};
const DuelPacket = struct {
    schema: []const u8,
    atlas_sha256: []const u8,
    scenes: []const DuelScene,
    art_origin: ?[]const u8 = null,
};

fn fits(rect: Rect, w: i32, h: i32) bool {
    return rect.x >= 0 and rect.y >= 0 and rect.w > 0 and rect.h > 0 and
        rect.w <= w and rect.h <= h and rect.x <= w - rect.w and rect.y <= h - rect.h;
}

test "Saturn-extracted audio/dice.zon validates via audio_route.loadDice and matches WAV SHA-256s" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const audio_dir = "../kit/work/build/saturn_pack/audio";

    const dice_bytes = cwd.readFileAlloc(io, audio_dir ++ "/dice.zon", allocator, .limited(4096)) catch |err| switch (err) {
        error.FileNotFound => return, // skip gracefully on disc-free checkouts
        else => return err,
    };
    defer allocator.free(dice_bytes);

    const dice = try audio_route.loadDice(allocator, dice_bytes);
    defer dice.deinit();
    for (dice.value.tracks) |track| {
        const rel = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ audio_dir, track.path });
        defer allocator.free(rel);
        const wav = try cwd.readFileAlloc(io, rel, allocator, .limited(@as(usize, track.frames) * 4 + 1024));
        defer allocator.free(wav);
        try std.testing.expect(track.matches(wav));
    }
}

test "Saturn-extracted audio/defeat.zon validates via audio_route.loadDefeat and matches WAV SHA-256" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const audio_dir = "../kit/work/build/saturn_pack/audio";

    const bytes = cwd.readFileAlloc(io, audio_dir ++ "/defeat.zon", allocator, .limited(4096)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(bytes);

    const parsed = try audio_route.loadDefeat(allocator, bytes);
    defer parsed.deinit();
    const track = parsed.value.track();
    const rel = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ audio_dir, track.path });
    defer allocator.free(rel);
    const wav = try cwd.readFileAlloc(io, rel, allocator, .limited(@as(usize, track.frames) * 4 + 1024));
    defer allocator.free(wav);
    try std.testing.expect(track.matches(wav));
}

test "Saturn-extracted audio/battle.zon validates via audio_route.loadBattle and matches CD-DA WAV SHA-256s" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const audio_dir = "../kit/work/build/saturn_pack/audio";

    const bytes = cwd.readFileAlloc(io, audio_dir ++ "/battle.zon", allocator, .limited(4096)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(bytes);

    const parsed = try audio_route.loadBattle(allocator, bytes);
    defer parsed.deinit();
    for (parsed.value.tracks) |track| {
        const rel = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ audio_dir, track.path });
        defer allocator.free(rel);
        const wav = try cwd.readFileAlloc(io, rel, allocator, .limited(@as(usize, track.frames) * 4 + 1024));
        defer allocator.free(wav);
        try std.testing.expect(track.matches(wav));
    }
}

test "Saturn-extracted war/war.zon exports all 9 canonical War scenarios matching WarRenderer paths" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const war_dir = "../kit/work/build/saturn_pack/war";

    const bytes = cwd.readFileAlloc(io, war_dir ++ "/war.zon", allocator, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(bytes);

    const Row = struct {
        index: u8,
        id: []const u8,
        sector_offset: u32,
        width: u32,
        height: u32,
        sky_tile_width: u32,
        sky_tile_height: u32,
        battlefield_file: []const u8,
        sky_file: []const u8,
        sky_tile_file: []const u8,
        composite_file: []const u8,
        battlefield_sha256: []const u8,
        sky_sha256: []const u8,
        composite_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        source_file: []const u8,
        scenarios: []const Row,
    };
    const parsed = try zon_load.parseWire(Manifest, allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-war/1", parsed.value.schema);
    try std.testing.expectEqual(@as(usize, 9), parsed.value.scenarios.len);
    for (parsed.value.scenarios) |sc| {
        try std.testing.expectEqual(@as(u32, 320), sc.width);
        try std.testing.expectEqual(@as(u32, 240), sc.height);
        try std.testing.expectEqual(@as(u32, 256), sc.sky_tile_width);
        try std.testing.expectEqual(@as(u32, 192), sc.sky_tile_height);
        // Verify the drop-in WarRenderer scenario files exist on disk.
        const bf_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ war_dir, sc.battlefield_file });
        defer allocator.free(bf_path);
        const sky_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ war_dir, sc.sky_file });
        defer allocator.free(sky_path);
        const bf_f = try cwd.openFile(io, bf_path, .{ .mode = .read_only });
        bf_f.close(io);
        const sky_f = try cwd.openFile(io, sky_path, .{ .mode = .read_only });
        sky_f.close(io);
    }
}

test "Saturn-extracted duel/presentation.zon parses, validates atlas bounds, and matches atlas SHA-256" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const pack_dir = "../kit/work/build/saturn_pack";

    const pres_bytes = cwd.readFileAlloc(io, pack_dir ++ "/duel/presentation.zon", allocator, .limited(2 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return, // skip gracefully on disc-free checkouts
        else => return err,
    };
    defer allocator.free(pres_bytes);

    const parsed = try zon_load.parseWire(DuelPacket, allocator, pres_bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("suikoden-duel-presentation/1", parsed.value.schema);
    try std.testing.expectEqualStrings("saturn-extracted-duel-art/1", parsed.value.art_origin.?);
    try std.testing.expectEqual(@as(usize, 3), parsed.value.scenes.len);

    const atlas_png = try cwd.readFileAlloc(io, pack_dir ++ "/duel/atlas.png", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(atlas_png);
    try std.testing.expect(atlas_png.len >= 24);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(atlas_png, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try std.testing.expectEqualStrings(&hex, parsed.value.atlas_sha256);

    const atlas_w: i32 = @intCast(std.mem.readInt(u32, atlas_png[16..20], .big));
    const atlas_h: i32 = @intCast(std.mem.readInt(u32, atlas_png[20..24], .big));
    for (parsed.value.scenes) |scene| {
        const bg = scene.backdrop orelse return error.MissingBackdrop;
        try std.testing.expect(fits(bg, atlas_w, atlas_h));
        try std.testing.expectEqual(@as(usize, 9), scene.exchanges.len);
        for (scene.idle ++ scene.defeat) |clip| {
            try std.testing.expect(clip.len > 0);
            for (clip) |f| {
                try std.testing.expect(f.ticks > 0);
                try std.testing.expect(fits(f.rect, atlas_w, atlas_h));
                try std.testing.expect(fits(.{ .x = f.x, .y = f.y, .w = f.rect.w, .h = f.rect.h }, 616, 154));
            }
        }
        for (scene.exchanges, 0..) |ex, ei| for (ex.clips) |clip| {
            try std.testing.expect(clip.len > 0);
            if (ei == 0) try std.testing.expect(clip.len > 5); // attack__attack has full multi-frame Saturn choreography!
            for (clip) |f| {
                try std.testing.expect(f.ticks > 0);
                try std.testing.expect(fits(f.rect, atlas_w, atlas_h));
            }
        };
    }

    // Verify standalone Saturn gameplay/duels.zon rules match exact Saturn IKKI.BIN stats & ticks!
    const rules_bytes = try cwd.readFileAlloc(io, pack_dir ++ "/gameplay/duels.zon", allocator, .limited(256 * 1024));
    defer allocator.free(rules_bytes);
    const HitDoc = struct { tick: i32, target: []const u8, kind: []const u8 };
    const ExDoc = struct { id: []const u8, updates: u32, hits: []const HitDoc };
    const FighterDoc = struct { id: []const u8, defeat_updates: u32 };
    const OppDoc = struct { maximum_hp: u16, hp: u16, attack: u16, defense: u16 };
    const DuelDoc = struct {
        id: []const u8,
        fighters: [2]FighterDoc,
        initial_opponent: OppDoc,
        exchanges: [9]ExDoc,
    };
    const RulesDoc = struct {
        schema: []const u8,
        duels: [3]DuelDoc,
    };
    const rules = try zon_load.parseWire(RulesDoc, allocator, rules_bytes, .{ .ignore_unknown_fields = true });
    defer rules.deinit();
    try std.testing.expectEqualStrings("suikoden.duel-rules.v1", rules.value.schema);
    // pahn_teo
    try std.testing.expectEqualStrings("pahn_teo", rules.value.duels[0].id);
    try std.testing.expectEqual(@as(u16, 370), rules.value.duels[0].initial_opponent.maximum_hp);
    try std.testing.expectEqual(@as(u16, 290), rules.value.duels[0].initial_opponent.attack);
    try std.testing.expectEqual(@as(u16, 150), rules.value.duels[0].initial_opponent.defense);
    try std.testing.expectEqual(@as(u32, 37), rules.value.duels[0].fighters[0].defeat_updates);
    try std.testing.expectEqual(@as(u32, 13), rules.value.duels[0].fighters[1].defeat_updates);
    try std.testing.expectEqual(@as(u32, 211), rules.value.duels[0].exchanges[0].updates);
    try std.testing.expectEqual(@as(usize, 2), rules.value.duels[0].exchanges[0].hits.len);
    // shu_kwanda
    try std.testing.expectEqualStrings("shu_kwanda", rules.value.duels[1].id);
    try std.testing.expectEqual(@as(u16, 280), rules.value.duels[1].initial_opponent.maximum_hp);
    try std.testing.expectEqual(@as(u32, 211), rules.value.duels[1].exchanges[0].updates);
    // shu_teo
    try std.testing.expectEqualStrings("shu_teo", rules.value.duels[2].id);
    try std.testing.expectEqual(@as(u16, 360), rules.value.duels[2].initial_opponent.maximum_hp);
    try std.testing.expectEqual(@as(u16, 180), rules.value.duels[2].initial_opponent.hp);
    try std.testing.expectEqual(@as(u32, 211), rules.value.duels[2].exchanges[0].updates);
    // Verify presentation clip totals match rule updates across EVERY scene and EVERY exchange!
    for (parsed.value.scenes, rules.value.duels) |sc, rd| {
        for (sc.defeat, rd.fighters) |clip, ft| {
            var sum: u32 = 0;
            for (clip) |f| sum += f.ticks;
            try std.testing.expectEqual(ft.defeat_updates, sum);
        }
        for (sc.exchanges, rd.exchanges) |pex, rex| {
            for (pex.clips) |clip| {
                var sum: u32 = 0;
                for (clip) |f| sum += f.ticks;
                try std.testing.expectEqual(rex.updates, sum);
            }
        }
    }
}

test "Saturn-extracted characters/characters.zon maps all 78 playable characters with portraits and sprites" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const path = "../kit/work/build/saturn_pack/characters/characters.zon";

    const bytes = cwd.readFileAlloc(io, path, allocator, .limited(2 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(bytes);

    const Row = struct {
        id: []const u8,
        source_character_id: u8,
        ments_index: u16,
        portrait_file: ?[]const u8 = null,
        portrait_sha256: ?[]const u8 = null,
        battle_sprite_file: []const u8,
        field_sprite_file: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        characters: []const Row,
    };
    const parsed = try zon_load.parseWire(Manifest, allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-characters/1", parsed.value.schema);
    try std.testing.expectEqual(@as(usize, 78), parsed.value.characters.len);
    for (parsed.value.characters) |row| {
        try std.testing.expect(row.portrait_file != null);
        try std.testing.expect(row.portrait_sha256 != null);
    }
}

test "Saturn-extracted video/opening.sjv + video/video.zon validate SJV1 framing and WAV audio" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const pack_dir = "../kit/work/build/saturn_pack";

    const bytes = cwd.readFileAlloc(io, pack_dir ++ "/video/video.zon", allocator, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(bytes);

    const VideoManifest = struct {
        schema: []const u8,
        width: u16,
        height: u16,
        fps: u16,
        frames: u32,
        sample_rate_hz: u32,
        video_path: []const u8,
        video_sha256: []const u8,
        audio_path: []const u8,
        audio_sha256: []const u8,
    };
    const parsed = try zon_load.parseWire(VideoManifest, allocator, bytes, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-video/1", parsed.value.schema);
    try std.testing.expectEqual(@as(u16, 320), parsed.value.width);
    try std.testing.expectEqual(@as(u16, 240), parsed.value.height);
    try std.testing.expectEqual(@as(u16, 15), parsed.value.fps);
    try std.testing.expectEqual(@as(u32, 1855), parsed.value.frames);
    try std.testing.expectEqual(@as(u32, 44100), parsed.value.sample_rate_hz);

    // Validate the SJV1 header and first PNG frame signature directly from disk.
    const sjv = try cwd.openFile(io, pack_dir ++ "/video/opening.sjv", .{ .mode = .read_only });
    defer sjv.close(io);
    var hdr: [22]u8 = undefined;
    try std.testing.expectEqual(hdr.len, try sjv.readPositionalAll(io, &hdr, 0));
    try std.testing.expectEqualStrings("SJV1", hdr[0..4]);
    try std.testing.expectEqual(@as(u16, 320), std.mem.readInt(u16, hdr[4..6], .little));
    try std.testing.expectEqual(@as(u16, 240), std.mem.readInt(u16, hdr[6..8], .little));
    try std.testing.expectEqual(@as(u16, 15), std.mem.readInt(u16, hdr[8..10], .little));
    try std.testing.expectEqual(@as(u32, 1855), std.mem.readInt(u32, hdr[10..14], .little));
    const frame0_off = std.mem.readInt(u32, hdr[14..18], .little);
    var png_sig: [16]u8 = undefined;
    try std.testing.expectEqual(png_sig.len, try sjv.readPositionalAll(io, &png_sig, frame0_off));
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR", &png_sig);
}

test "Saturn-extracted gameplay/{growth,roster_templates}.zon validate against engine content modules" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const gp_dir = "../kit/work/build/saturn_pack/gameplay";

    const growth_bytes = cwd.readFileAlloc(io, gp_dir ++ "/growth.zon", allocator, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(growth_bytes);
    const exp_bytes = try cwd.readFileAlloc(io, gp_dir ++ "/exp_award.zon", allocator, .limited(64 * 1024));
    defer allocator.free(exp_bytes);

    const GrowthDoc = struct {
        schema: []const u8,
        exp_per_level: u16,
        max_level: u8,
        stat_table: [growth_content.table_entries]u32,
        hp_table: [growth_content.table_entries]u32,
    };
    const ExpDoc = struct {
        entries: [growth_content.xp_entries]u32,
        min_award: u32,
        double_class: u8,
    };
    const gdoc = try zon_load.parseWire(GrowthDoc, allocator, growth_bytes, .{ .ignore_unknown_fields = true });
    defer gdoc.deinit();
    const edoc = try zon_load.parseWire(ExpDoc, allocator, exp_bytes, .{ .ignore_unknown_fields = true });
    defer edoc.deinit();
    const tables: growth_content.GrowthTables = .{
        .stat_table = gdoc.value.stat_table,
        .hp_table = gdoc.value.hp_table,
        .xp_table = edoc.value.entries,
    };
    try tables.validate();
    try std.testing.expectEqual(@as(u32, 835), tables.hp_table[0]);
    try std.testing.expectEqual(@as(u32, 242), tables.stat_table[0]);
    try std.testing.expectEqual(@as(u32, 1), tables.xp_table[0]);

    const roster_bytes = try cwd.readFileAlloc(io, gp_dir ++ "/roster_templates.zon", allocator, .limited(512 * 1024));
    defer allocator.free(roster_bytes);
    const roster = try zon_load.parseWire(character_content.RosterTemplates, allocator, roster_bytes, .{});
    defer roster.deinit();
    try roster.value.validate();
    try std.testing.expectEqual(@as(u32, 8), roster.value.templates[0].id); // Hero
    try std.testing.expectEqual(@as(u16, 17), roster.value.templates[0].hp_max);
    try std.testing.expectEqualStrings("hero", roster.value.templates[0].name.?);
    try std.testing.expectEqual(@as(u32, 2), roster.value.templates[1].id); // Gremio
    try std.testing.expectEqual(@as(u32, 6), roster.value.templates[2].id); // Pahn
}

test "Saturn-extracted war_rules, unites, encounters, and field_index validate standalone completeness" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const pack_dir = "../kit/work/build/saturn_pack";

    const wr_bytes = cwd.readFileAlloc(io, pack_dir ++ "/gameplay/war_rules.zon", allocator, .limited(256 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer allocator.free(wr_bytes);
    const WarUnit = struct { unit_type: u8, strength: u8, commander_id: u8, commander_name_jp: []const u8 };
    const WarScen = struct { index: u8, id: []const u8, enemy_units: []const WarUnit, phase_bytes: []const u16 };
    const WarRulesDoc = struct {
        schema: []const u8,
        star_character_ids: [108]u8,
        star_abilities: [108]u8,
        matchup_matrix: [28]u8,
        scenarios: [9]WarScen,
    };
    const wr = try zon_load.parseWire(WarRulesDoc, allocator, wr_bytes, .{ .ignore_unknown_fields = true });
    defer wr.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-war-rules/1", wr.value.schema);
    try std.testing.expectEqual(@as(u8, 8), wr.value.star_character_ids[0]); // Hero
    try std.testing.expectEqual(@as(usize, 5), wr.value.scenarios[0].enemy_units.len);
    try std.testing.expectEqual(@as(usize, 3), wr.value.scenarios[4].enemy_units.len); // Teo before fire spear
    try std.testing.expectEqual(@as(u8, 30), wr.value.scenarios[4].enemy_units[0].strength);
    try std.testing.expectEqual(@as(usize, 6), wr.value.scenarios[8].enemy_units.len); // Gregminster

    const un_bytes = try cwd.readFileAlloc(io, pack_dir ++ "/gameplay/unites.zon", allocator, .limited(256 * 1024));
    defer allocator.free(un_bytes);
    const UniteRow = struct { slot: u8, unite_id: u8, name_jp: []const u8, target_flags: u16, participant_count: u8, participants: []const u16 };
    const UnitesDoc = struct { schema: []const u8, unites: []const UniteRow };
    const un = try zon_load.parseWire(UnitesDoc, allocator, un_bytes, .{ .ignore_unknown_fields = true });
    defer un.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-unites/1", un.value.schema);
    try std.testing.expectEqual(@as(usize, 32), un.value.unites.len);

    const enc_bytes = try cwd.readFileAlloc(io, pack_dir ++ "/gameplay/encounters.zon", allocator, .limited(256 * 1024));
    defer allocator.free(enc_bytes);
    const EncDoc = struct { schema: []const u8, total_banks: usize, coliseum_banks: usize };
    const enc = try zon_load.parseWire(EncDoc, allocator, enc_bytes, .{ .ignore_unknown_fields = true });
    defer enc.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-encounters/1", enc.value.schema);
    try std.testing.expectEqual(@as(usize, 54), enc.value.total_banks);
    try std.testing.expectEqual(@as(usize, 6), enc.value.coliseum_banks);

    const fld_bytes = try cwd.readFileAlloc(io, pack_dir ++ "/field/field_index.zon", allocator, .limited(256 * 1024));
    defer allocator.free(fld_bytes);
    const FieldIdxDoc = struct { schema: []const u8, sub_area_count: usize, total_rooms: usize, total_entities: usize, scripted_entities: usize };
    const fld = try zon_load.parseWire(FieldIdxDoc, allocator, fld_bytes, .{ .ignore_unknown_fields = true });
    defer fld.deinit();
    try std.testing.expectEqualStrings("suikoden-saturn-field-index/1", fld.value.schema);
    try std.testing.expectEqual(@as(usize, 89), fld.value.sub_area_count);
    try std.testing.expectEqual(@as(usize, 1148), fld.value.total_rooms);
    try std.testing.expect(fld.value.total_entities >= 5000);
    try std.testing.expect(fld.value.scripted_entities >= 4000);
}
