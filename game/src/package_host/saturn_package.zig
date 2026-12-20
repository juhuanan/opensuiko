//! Standalone Sega Saturn runtime package loader and headless boot verifier.
//!
//! Loads and validates a self-contained Sega Saturn content directory built by
//! `suikoden-saturn-compiler build-engine-pack` (and optionally `extract-video`)
//! with zero PS1 disc or PS1 canonical package dependency:
//!   - `pack.zon` (`suikoden-saturn-engine-pack/1`, `platform = "sega-saturn"`)
//!   - `gameplay/growth.zon` + `gameplay/exp_award.zon` -> `growth_content.GrowthTables`
//!   - `gameplay/roster_templates.zon` -> `character_content.RosterTemplates` (78/78)
//!   - `gameplay/duels.zon` (`suikoden.duel-rules.v1`, 3 duels x 9 exchanges)
//!   - `gameplay/war_rules.zon` (`suikoden-saturn-war-rules/1`, 108 stars, 9 scenarios)
//!   - `gameplay/items.zon` (181 items), `gameplay/magic.zon` (34 runes, 39 spells),
//!     `gameplay/weapons.zon` (79 3-tier weapons), `gameplay/unites.zon` (32 unites),
//!     `gameplay/encounters.zon` (54 encounter banks incl. 6 Coliseum)
//!   - `audio/dice.zon` (`audio_route.loadDice`), `audio/defeat.zon` (`audio_route.loadDefeat`),
//!     and optional `audio/battle.zon` (`audio_route.loadBattle`) with WAV SHA-256 checks
//!   - `duel/presentation.zon` + `duel/atlas.png` (`saturn-extracted-duel-art/1`,
//!     SHA-256 + PNG IHDR bounds + tick-sum parity against `gameplay/duels.zon`)
//!   - `war/war.zon` + all 9 `war/scenarios/<id>_{battlefield,sky}.png` files
//!   - `field/field_index.zon` + all 89 sub-area ZON files (1,148 rooms, 5,044 entities)
//!   - optional `video/video.zon` + `video/opening.sjv` (SJV1 header + PNG sig) + `video/opening.wav`
const std = @import("std");
const audio_route = @import("audio_route");
const character_content = @import("character_content");
const growth_content = @import("growth_content");
const zon_load = @import("zon_load");

pub const pack_schema = "suikoden-saturn-engine-pack/1";
pub const platform_id = "sega-saturn";
pub const duel_origin = "saturn-extracted-duel-art/1";

pub const Diagnostic = struct {
    path: []const u8 = "",
    cause: ?anyerror = null,
    path_storage: [512]u8 = undefined,

    pub fn record(self: *Diagnostic, path: []const u8, err: anyerror) anyerror {
        const n = @min(path.len, self.path_storage.len);
        @memcpy(self.path_storage[0..n], path[0..n]);
        self.path = self.path_storage[0..n];
        self.cause = err;
        return err;
    }
};

pub const PackHeader = struct {
    schema: []const u8,
    platform: []const u8,
    release: []const u8,
    boot_sha256: []const u8,
    duel_art_origin: []const u8,
    duel_atlas_sha256: []const u8,
    duel_presentation_sha256: []const u8,
    characters_matched: usize,
    portraits_exported: usize,
    stills_exported: usize,
    world_regions_exported: usize,
    war_scenes_exported: usize,
    proven_audio_tracks: usize,
};

pub const DuelHit = struct { tick: i32, target: []const u8, kind: []const u8 };
pub const DuelExchangeRule = struct { id: []const u8, updates: u32, hits: []const DuelHit };
pub const DuelFighterRule = struct { id: []const u8, defeat_updates: u32 };
pub const DuelOpponent = struct { maximum_hp: u16, hp: u16, attack: u16, defense: u16 };
pub const DuelRule = struct {
    id: []const u8,
    fighters: [2]DuelFighterRule,
    initial_opponent: DuelOpponent,
    exchanges: [9]DuelExchangeRule,
};
pub const DuelRules = struct {
    schema: []const u8,
    duels: [3]DuelRule,
};

pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
pub const DuelFrame = struct {
    rect: Rect,
    ticks: u16,
    x: i32,
    y: i32,
    mirror: bool = false,
    flash: bool = false,
    visible: bool = true,
};
pub const DuelExchangeClip = struct { id: []const u8, clips: [2][]const DuelFrame };
pub const DuelSceneArt = struct {
    id: []const u8,
    backdrop: ?Rect = null,
    gauges: ?[2]Rect = null,
    idle: [2][]const DuelFrame,
    defeat: [2][]const DuelFrame,
    exchanges: []const DuelExchangeClip,
};
pub const DuelPresentation = struct {
    schema: []const u8,
    atlas_sha256: []const u8,
    art_origin: ?[]const u8 = null,
    scenes: []const DuelSceneArt,
};

pub const WarUnit = struct { unit_type: u8, strength: u8, commander_id: u8, commander_name_jp: []const u8 };
pub const WarScenarioRule = struct { index: u8, id: []const u8, enemy_units: []const WarUnit, phase_bytes: []const u16 };
pub const WarRules = struct {
    schema: []const u8,
    star_character_ids: [108]u8,
    star_abilities: [108]u8,
    matchup_matrix: [28]u8,
    scenarios: [9]WarScenarioRule,
};

pub const ItemRow = struct {
    id: u16,
    name_jp: []const u8,
    price: u32,
    flags: u16,
    param0: u8,
    param1: u8,
    stat_tail: [8]u8,
};
pub const ItemsDoc = struct { schema: []const u8, items: []const ItemRow };

pub const RuneRow = struct { id: u8, name_jp: []const u8, rune_type: u32, spell_ids: [4]u8 };
pub const SpellRow = struct { id: u8, name_jp: []const u8, target_flags: u16 };
pub const MagicDoc = struct {
    schema: []const u8,
    mp_thresholds: [37]u8,
    runes: []const RuneRow,
    spells: []const SpellRow,
};

pub const UniteRow = struct {
    slot: u8,
    unite_id: u8,
    name_jp: []const u8,
    target_flags: u16,
    participant_count: u8,
    participants: []const u16,
};
pub const UnitesDoc = struct { schema: []const u8, unites: []const UniteRow };

pub const FieldSubAreaRef = struct {
    container: []const u8,
    vfs_id: u16,
    sub_index: u16,
    encounter_area_id: i32,
    room_count: u32,
    entity_count: usize,
    scripted_entities: usize,
    file: []const u8,
};
pub const FieldIndex = struct {
    schema: []const u8,
    sub_area_count: usize,
    total_rooms: usize,
    total_entities: usize,
    scripted_entities: usize,
    sub_areas: []const FieldSubAreaRef,
};

pub const VideoInfo = struct {
    width: u16,
    height: u16,
    fps: u16,
    frames: u32,
    sample_rate_hz: u32,
};

/// Minimal headless Saturn new-game session bootstrapped strictly from the
/// loaded Sega Saturn package (zero PS1 assets or tables).
pub const NewGameState = struct {
    hero_id: u32,
    hero_name: []const u8,
    hero_level: u8,
    hero_hp_max: u16,
    hero_hp: u16,
    hero_stats: [6]u8,
    money: u32,
    start_area_container: []const u8,
    start_room_count: u32,
    available_duels: usize,
    available_war_scenarios: usize,
};

pub const Package = struct {
    arena: *std.heap.ArenaAllocator,
    header: PackHeader,
    growth: growth_content.GrowthTables,
    roster: character_content.RosterTemplates,
    duel_rules: DuelRules,
    duel_art: DuelPresentation,
    duel_atlas_width: i32,
    duel_atlas_height: i32,
    war_rules: WarRules,
    items: []const ItemRow,
    magic: MagicDoc,
    unites: []const UniteRow,
    encounter_bank_count: usize,
    coliseum_bank_count: usize,
    world_portal_count: usize,
    world_monster_count: usize,
    world_formation_count: usize,
    service_call_count: usize,
    bestiary_monster_count: usize,
    sfx_waveform_count: usize,
    field_index: FieldIndex,
    dice_audio: audio_route.DiceContent,
    defeat_audio: audio_route.DefeatContent,
    battle_audio: ?audio_route.BattleContent,
    video: ?VideoInfo,

    pub fn deinit(self: *Package) void {
        const backing = self.arena.child_allocator;
        self.arena.deinit();
        backing.destroy(self.arena);
        self.* = undefined;
    }

    /// Bootstrap a headless Saturn new-game state from the loaded package.
    pub fn bootNewGame(self: *const Package) !NewGameState {
        const hero = self.roster.templates[0];
        if (hero.id != 8) return error.UnexpectedSaturnHeroId;
        // Gregminster Palace is MURA_A1 sub_index 9 (20 rooms, VAA.BIN twin).
        var start_container: []const u8 = "MURA_A1.BIN";
        var start_rooms: u32 = 0;
        for (self.field_index.sub_areas) |sa| {
            if (std.mem.eql(u8, sa.container, "MURA_A1.BIN") and sa.sub_index == 9) {
                start_container = sa.container;
                start_rooms = sa.room_count;
                break;
            }
        }
        if (start_rooms == 0) return error.MissingSaturnStartArea;
        return .{
            .hero_id = hero.id,
            .hero_name = hero.name orelse "hero",
            .hero_level = hero.level,
            .hero_hp_max = hero.hp_max,
            .hero_hp = hero.hp_current,
            .hero_stats = hero.stats,
            .money = 1500,
            .start_area_container = start_container,
            .start_room_count = start_rooms,
            .available_duels = self.duel_rules.duels.len,
            .available_war_scenarios = self.war_rules.scenarios.len,
        };
    }

    pub fn load(
        backing: std.mem.Allocator,
        io: std.Io,
        dir: std.Io.Dir,
        verify_media_hashes: bool,
        diag: *Diagnostic,
    ) !Package {
        const arena = try backing.create(std.heap.ArenaAllocator);
        arena.* = std.heap.ArenaAllocator.init(backing);
        errdefer {
            arena.deinit();
            backing.destroy(arena);
        }
        const a = arena.allocator();

        // 1. Top-level pack.zon
        const pack_bytes = readBounded(dir, io, a, "pack.zon", 64 * 1024, diag) catch |e| return e;
        const header = (zon_load.parseWire(PackHeader, a, pack_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("pack.zon", e)).value;
        if (!std.mem.eql(u8, header.schema, pack_schema) or !std.mem.eql(u8, header.platform, platform_id)) {
            return diag.record("pack.zon", error.InvalidSaturnPackHeader);
        }
        if (!std.mem.eql(u8, header.duel_art_origin, duel_origin)) {
            return diag.record("pack.zon", error.InvalidDuelArtOrigin);
        }

        // 2. Growth tables (`gameplay/growth.zon` + `gameplay/exp_award.zon`)
        const growth_bytes = try readBounded(dir, io, a, "gameplay/growth.zon", 64 * 1024, diag);
        const exp_bytes = try readBounded(dir, io, a, "gameplay/exp_award.zon", 64 * 1024, diag);
        const GrowthDoc = struct {
            schema: []const u8,
            stat_table: [growth_content.table_entries]u32,
            hp_table: [growth_content.table_entries]u32,
        };
        const ExpDoc = struct { entries: [growth_content.xp_entries]u32 };
        const gdoc = (zon_load.parseWire(GrowthDoc, a, growth_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/growth.zon", e)).value;
        const edoc = (zon_load.parseWire(ExpDoc, a, exp_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/exp_award.zon", e)).value;
        const growth: growth_content.GrowthTables = .{
            .stat_table = gdoc.stat_table,
            .hp_table = gdoc.hp_table,
            .xp_table = edoc.entries,
        };
        growth.validate() catch |e| return diag.record("gameplay/growth.zon", e);

        // 3. Roster templates (`gameplay/roster_templates.zon`, 78/78)
        const roster_bytes = try readBounded(dir, io, a, "gameplay/roster_templates.zon", 512 * 1024, diag);
        const roster = (zon_load.parseWire(character_content.RosterTemplates, a, roster_bytes, .{}) catch |e| return diag.record("gameplay/roster_templates.zon", e)).value;
        roster.validate() catch |e| return diag.record("gameplay/roster_templates.zon", e);

        // 4. Duel rules + Duel presentation + Atlas bounds & SHA-256
        const duel_rules_bytes = try readBounded(dir, io, a, "gameplay/duels.zon", 256 * 1024, diag);
        const duel_rules = (zon_load.parseWire(DuelRules, a, duel_rules_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/duels.zon", e)).value;
        if (!std.mem.eql(u8, duel_rules.schema, "suikoden.duel-rules.v1")) {
            return diag.record("gameplay/duels.zon", error.InvalidDuelRulesSchema);
        }

        const pres_bytes = try readBounded(dir, io, a, "duel/presentation.zon", 2 * 1024 * 1024, diag);
        if (verify_media_hashes and !std.mem.eql(u8, &sha256Hex(pres_bytes), header.duel_presentation_sha256)) {
            return diag.record("duel/presentation.zon", error.DuelPresentationHashMismatch);
        }
        const duel_art = (zon_load.parseWire(DuelPresentation, a, pres_bytes, .{}) catch |e| return diag.record("duel/presentation.zon", e)).value;
        if (!std.mem.eql(u8, duel_art.schema, "suikoden-duel-presentation/1") or
            duel_art.art_origin == null or !std.mem.eql(u8, duel_art.art_origin.?, duel_origin) or
            duel_art.scenes.len != 3)
        {
            return diag.record("duel/presentation.zon", error.InvalidDuelPresentation);
        }

        const atlas_png = try readBounded(dir, io, a, "duel/atlas.png", 16 * 1024 * 1024, diag);
        if (atlas_png.len < 24 or !std.mem.eql(u8, atlas_png[0..8], "\x89PNG\r\n\x1a\n")) {
            return diag.record("duel/atlas.png", error.InvalidDuelAtlas);
        }
        if (verify_media_hashes) {
            const atlas_hex = sha256Hex(atlas_png);
            if (!std.mem.eql(u8, &atlas_hex, duel_art.atlas_sha256) or !std.mem.eql(u8, &atlas_hex, header.duel_atlas_sha256)) {
                return diag.record("duel/atlas.png", error.DuelAtlasHashMismatch);
            }
        }
        const atlas_w: i32 = @intCast(std.mem.readInt(u32, atlas_png[16..20], .big));
        const atlas_h: i32 = @intCast(std.mem.readInt(u32, atlas_png[20..24], .big));
        for (duel_art.scenes, duel_rules.duels) |sc, rd| {
            if (!std.mem.eql(u8, sc.id, rd.id) or sc.backdrop == null or !fits(sc.backdrop.?, atlas_w, atlas_h) or sc.exchanges.len != 9) {
                return diag.record("duel/presentation.zon", error.InvalidDuelPresentation);
            }
            for (sc.defeat, rd.fighters) |clip, ft| {
                var sum: u32 = 0;
                for (clip) |f| {
                    if (f.ticks == 0 or !fits(f.rect, atlas_w, atlas_h)) return diag.record("duel/presentation.zon", error.InvalidDuelAtlas);
                    sum += f.ticks;
                }
                if (sum != ft.defeat_updates) return diag.record("duel/presentation.zon", error.DuelTimingMismatch);
            }
            for (sc.exchanges, rd.exchanges) |pex, rex| {
                for (pex.clips) |clip| {
                    var sum: u32 = 0;
                    for (clip) |f| {
                        if (f.ticks == 0 or !fits(f.rect, atlas_w, atlas_h)) return diag.record("duel/presentation.zon", error.InvalidDuelAtlas);
                        sum += f.ticks;
                    }
                    if (sum != rex.updates) return diag.record("duel/presentation.zon", error.DuelTimingMismatch);
                }
            }
        }

        // 5. War rules (`gameplay/war_rules.zon`) + War scenario PNGs (`war/war.zon`)
        const wr_bytes = try readBounded(dir, io, a, "gameplay/war_rules.zon", 256 * 1024, diag);
        const war_rules = (zon_load.parseWire(WarRules, a, wr_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/war_rules.zon", e)).value;
        if (!std.mem.eql(u8, war_rules.schema, "suikoden-saturn-war-rules/1")) {
            return diag.record("gameplay/war_rules.zon", error.InvalidWarRulesSchema);
        }
        const war_manifest_bytes = try readBounded(dir, io, a, "war/war.zon", 64 * 1024, diag);
        const WarManifest = struct {
            schema: []const u8,
            scenarios: []const struct { id: []const u8, battlefield_file: []const u8, sky_file: []const u8 },
        };
        const war_manifest = (zon_load.parseWire(WarManifest, a, war_manifest_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("war/war.zon", e)).value;
        if (war_manifest.scenarios.len != 9) return diag.record("war/war.zon", error.InvalidWarScenarioCount);
        for (war_manifest.scenarios) |sc| {
            const bf_path = try std.fmt.allocPrint(a, "war/{s}", .{sc.battlefield_file});
            const sky_path = try std.fmt.allocPrint(a, "war/{s}", .{sc.sky_file});
            dir.access(io, bf_path, .{}) catch |e| return diag.record(bf_path, e);
            dir.access(io, sky_path, .{}) catch |e| return diag.record(sky_path, e);
        }

        // 6. Items, Magic, Weapons, Unites, Encounters
        const items_bytes = try readBounded(dir, io, a, "gameplay/items.zon", 512 * 1024, diag);
        const items_doc = (zon_load.parseWire(ItemsDoc, a, items_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/items.zon", e)).value;
        if (items_doc.items.len != 181) return diag.record("gameplay/items.zon", error.UnexpectedSaturnItemCount);

        const magic_bytes = try readBounded(dir, io, a, "gameplay/magic.zon", 256 * 1024, diag);
        const magic_doc = (zon_load.parseWire(MagicDoc, a, magic_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/magic.zon", e)).value;
        if (magic_doc.runes.len != 34) return diag.record("gameplay/magic.zon", error.UnexpectedSaturnRuneCount);

        const unites_bytes = try readBounded(dir, io, a, "gameplay/unites.zon", 256 * 1024, diag);
        const unites_doc = (zon_load.parseWire(UnitesDoc, a, unites_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/unites.zon", e)).value;
        if (unites_doc.unites.len != 32) return diag.record("gameplay/unites.zon", error.UnexpectedSaturnUniteCount);

        const enc_bytes = try readBounded(dir, io, a, "gameplay/encounters.zon", 256 * 1024, diag);
        const EncDoc = struct { schema: []const u8, total_banks: usize, coliseum_banks: usize };
        const enc_doc = (zon_load.parseWire(EncDoc, a, enc_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/encounters.zon", e)).value;
        if (enc_doc.total_banks != 54) return diag.record("gameplay/encounters.zon", error.UnexpectedSaturnEncounterBankCount);

        const wd_bytes = try readBounded(dir, io, a, "world/world_data.zon", 512 * 1024, diag);
        const WdDoc = struct { schema: []const u8, total_portals: usize, total_monsters: usize, total_formations: usize };
        const wd_doc = (zon_load.parseWire(WdDoc, a, wd_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("world/world_data.zon", e)).value;
        if (wd_doc.total_monsters < 30 or wd_doc.total_portals < 100) return diag.record("world/world_data.zon", error.UnexpectedSaturnWorldData);

        const svc_bytes = try readBounded(dir, io, a, "gameplay/services.zon", 512 * 1024, diag);
        const SvcDoc = struct { schema: []const u8, summary: struct { total_calls: usize } };
        const svc_doc = (zon_load.parseWire(SvcDoc, a, svc_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("gameplay/services.zon", e)).value;
        if (svc_doc.summary.total_calls == 0) return diag.record("gameplay/services.zon", error.UnexpectedSaturnServices);

        const mon_bytes = try readBounded(dir, io, a, "monsters/monsters.zon", 2 * 1024 * 1024, diag);
        const MonDoc = struct { schema: []const u8, total_monsters: usize };
        const mon_doc = (zon_load.parseWire(MonDoc, a, mon_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("monsters/monsters.zon", e)).value;
        if (mon_doc.total_monsters < 150) return diag.record("monsters/monsters.zon", error.UnexpectedSaturnBestiary);

        const sfx_bytes = try readBounded(dir, io, a, "audio/sfx/sfx.zon", 2 * 1024 * 1024, diag);
        const SfxDoc = struct { schema: []const u8, ton_banks: usize, waveforms: usize };
        const sfx_doc = (zon_load.parseWire(SfxDoc, a, sfx_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("audio/sfx/sfx.zon", e)).value;
        if (sfx_doc.waveforms < 200) return diag.record("audio/sfx/sfx.zon", error.UnexpectedSaturnSfxCount);

        // 7. Field Index + Sub-area presence check (all 89 sub-areas, 1,148 rooms)
        const fld_bytes = try readBounded(dir, io, a, "field/field_index.zon", 256 * 1024, diag);
        const field_index = (zon_load.parseWire(FieldIndex, a, fld_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("field/field_index.zon", e)).value;
        if (field_index.sub_areas.len != 89 or field_index.total_rooms != 1148) {
            return diag.record("field/field_index.zon", error.UnexpectedSaturnFieldIndex);
        }
        for (field_index.sub_areas) |sa| {
            const rel = try std.fmt.allocPrint(a, "field/{s}", .{sa.file});
            dir.access(io, rel, .{}) catch |e| return diag.record(rel, e);
        }

        // 8. Audio manifests validated directly by `audio_route`
        const dice_bytes = try readBounded(dir, io, a, "audio/dice.zon", 4096, diag);
        const dice_audio = (audio_route.loadDice(a, dice_bytes) catch |e| return diag.record("audio/dice.zon", e)).value;
        if (verify_media_hashes) {
            for (dice_audio.tracks) |t| try verifyAudioTrack(dir, io, a, t, diag);
        }

        const defeat_bytes = try readBounded(dir, io, a, "audio/defeat.zon", 4096, diag);
        const defeat_audio = (audio_route.loadDefeat(a, defeat_bytes) catch |e| return diag.record("audio/defeat.zon", e)).value;
        if (verify_media_hashes) {
            try verifyAudioTrack(dir, io, a, defeat_audio.track(), diag);
        }

        var battle_audio: ?audio_route.BattleContent = null;
        if (dir.readFileAlloc(io, "audio/battle.zon", a, .limited(4096))) |battle_bytes| {
            const ba = (audio_route.loadBattle(a, battle_bytes) catch |e| return diag.record("audio/battle.zon", e)).value;
            if (verify_media_hashes) {
                for (ba.tracks) |t| try verifyAudioTrack(dir, io, a, t, diag);
            }
            battle_audio = ba;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return diag.record("audio/battle.zon", err),
        }

        // 9. Optional Opening FMV (`video/video.zon` + `video/opening.sjv` + `video/opening.wav`)
        var video_info: ?VideoInfo = null;
        if (dir.readFileAlloc(io, "video/video.zon", a, .limited(64 * 1024))) |vid_bytes| {
            const VidDoc = struct { schema: []const u8, width: u16, height: u16, fps: u16, frames: u32, sample_rate_hz: u32 };
            const vd = (zon_load.parseWire(VidDoc, a, vid_bytes, .{ .ignore_unknown_fields = true }) catch |e| return diag.record("video/video.zon", e)).value;
            const sjv = dir.openFile(io, "video/opening.sjv", .{ .mode = .read_only }) catch |e| return diag.record("video/opening.sjv", e);
            defer sjv.close(io);
            var hdr: [14]u8 = undefined;
            if ((sjv.readPositionalAll(io, &hdr, 0) catch |e| return diag.record("video/opening.sjv", e)) != hdr.len or
                !std.mem.eql(u8, hdr[0..4], "SJV1") or
                std.mem.readInt(u16, hdr[4..6], .little) != vd.width or
                std.mem.readInt(u16, hdr[6..8], .little) != vd.height or
                std.mem.readInt(u32, hdr[10..14], .little) != vd.frames)
            {
                return diag.record("video/opening.sjv", error.InvalidSjvHeader);
            }
            dir.access(io, "video/opening.wav", .{}) catch |e| return diag.record("video/opening.wav", e);
            video_info = .{
                .width = vd.width,
                .height = vd.height,
                .fps = vd.fps,
                .frames = vd.frames,
                .sample_rate_hz = vd.sample_rate_hz,
            };
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return diag.record("video/video.zon", err),
        }

        return .{
            .arena = arena,
            .header = header,
            .growth = growth,
            .roster = roster,
            .duel_rules = duel_rules,
            .duel_art = duel_art,
            .duel_atlas_width = atlas_w,
            .duel_atlas_height = atlas_h,
            .war_rules = war_rules,
            .items = items_doc.items,
            .magic = magic_doc,
            .unites = unites_doc.unites,
            .encounter_bank_count = enc_doc.total_banks,
            .coliseum_bank_count = enc_doc.coliseum_banks,
            .world_portal_count = wd_doc.total_portals,
            .world_monster_count = wd_doc.total_monsters,
            .world_formation_count = wd_doc.total_formations,
            .service_call_count = svc_doc.summary.total_calls,
            .bestiary_monster_count = mon_doc.total_monsters,
            .sfx_waveform_count = sfx_doc.waveforms,
            .field_index = field_index,
            .dice_audio = dice_audio,
            .defeat_audio = defeat_audio,
            .battle_audio = battle_audio,
            .video = video_info,
        };
    }
};

/// Fast probe to distinguish a standalone Sega Saturn content package
/// (`pack.zon` with `suikoden-saturn-engine-pack/1`) from a PS1 package.
pub fn isSaturnPack(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8) bool {
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{}) catch return false;
    defer dir.close(io);
    const bytes = dir.readFileAlloc(io, "pack.zon", allocator, .limited(16 * 1024)) catch return false;
    defer allocator.free(bytes);
    return std.mem.indexOf(u8, bytes, pack_schema) != null and
        std.mem.indexOf(u8, bytes, platform_id) != null;
}

fn readBounded(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, path: []const u8, limit: usize, diag: *Diagnostic) ![]u8 {
    return dir.readFileAlloc(io, path, allocator, .limited(limit)) catch |err| return diag.record(path, err);
}

fn verifyAudioTrack(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, track: audio_route.StreamTrack, diag: *Diagnostic) !void {
    const rel = try std.fmt.allocPrint(allocator, "audio/{s}", .{track.path});
    const limit = @as(usize, track.frames) * 4 + 4096;
    const wav = try readBounded(dir, io, allocator, rel, limit, diag);
    if (!track.matches(wav)) return diag.record(rel, error.AudioHashMismatch);
}

fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn fits(rect: Rect, w: i32, h: i32) bool {
    return rect.x >= 0 and rect.y >= 0 and rect.w > 0 and rect.h > 0 and
        rect.w <= w and rect.h <= h and rect.x <= w - rect.w and rect.y <= h - rect.h;
}

test "fits validates atlas rectangle bounds" {
    try std.testing.expect(fits(.{ .x = 0, .y = 0, .w = 64, .h = 64 }, 1024, 1024));
    try std.testing.expect(!fits(.{ .x = 961, .y = 0, .w = 64, .h = 64 }, 1024, 1024));
    try std.testing.expect(!fits(.{ .x = -1, .y = 0, .w = 64, .h = 64 }, 1024, 1024));
}
