const std = @import("std");
const zon_load = @import("zon_load");
const field = @import("field");
const s1_story_runtime = @import("s1_story_runtime");
const s2_event_runtime = @import("s2_event_runtime");
const battle = @import("battle");
const journey = @import("journey");
const journey_battle = @import("journey_battle");
const merchants = @import("s2_merchants");
const roster_sources = @import("s2_roster");
const route_graph = @import("s2_campaign_graph");
pub const s2_staging = @import("s2_stage_exchange");
const s2_catalogue = @import("s2_item_catalogue");
const shared_catalogue = @import("item_ledger").catalogue;
const policies = @import("campaign_policies_data");
const localization = @import("journey_localization.zig");
const ui_font = @import("ui_font");
const audio_route = @import("audio_route");
const start_party = @import("s2_start_party");
const new_game = @import("new_game");
pub const BattleRooms = @import("field_events").BattleRooms;
const optional_games = journey.dice.games;
pub const dice_presentation = @import("dice_presentation");
const world_view = @import("world_view");
pub const duel_presentation = @import("duel_presentation");
pub const title = @import("pause_menu").title;

pub const Diagnostic = struct {
    path: []const u8 = "",
    cause: ?anyerror = null,
    path_storage: [1024]u8 = undefined,

    fn record(self: *Diagnostic, path: []const u8, cause: anyerror) anyerror {
        // Failed package loads release their arena before the caller prints this path.
        const count = @min(path.len, self.path_storage.len);
        @memcpy(self.path_storage[0..count], path[0..count]);
        self.path = self.path_storage[0..count];
        self.cause = cause;
        return cause;
    }
};

pub const LoadOptions = struct {
    allow_modified: bool = false,
};

pub fn checkMovies(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !void {
    return checkMoviesWithOptions(allocator, io, directory, diagnostic, .{});
}

pub fn checkMoviesWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !void {
    const path = "video/movies.zon";
    const Movie = struct {
        id: title.MovieStage,
        video_path: []const u8,
        video_sha256: []const u8,
        audio_path: []const u8,
        audio_sha256: []const u8,
    };
    const Manifest = struct { schema: []const u8, movies: [title.movie_specs.len]Movie };
    const bytes = try read(allocator, io, directory, path, 64 * 1024, diagnostic);
    defer allocator.free(bytes);
    const manifest = zon_load.parseFromSlice(Manifest, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(path, err);
    defer manifest.deinit();
    if (!std.mem.eql(u8, manifest.value.schema, "suikoden-movies/1")) return diagnostic.record(path, error.InvalidMovieManifest);
    inline for (title.movie_specs) |spec| {
        const movie = for (manifest.value.movies) |entry| {
            if (entry.id == spec.stage) break entry;
        } else return diagnostic.record(path, error.MissingMovieStage);
        inline for (.{
            .{ "video/" ++ spec.id ++ ".sjv", movie.video_path, movie.video_sha256 },
            .{ "video/" ++ spec.id ++ ".wav", movie.audio_path, movie.audio_sha256 },
        }) |resource| {
            const expected_path, const declared_path, const expected_hash = resource;
            if (!std.mem.eql(u8, expected_path, declared_path)) return diagnostic.record(path, error.InvalidMoviePath);
            if (!options.allow_modified) {
                const actual = @import("journey_manifest").hashFile(directory, io, expected_path) catch |err| return diagnostic.record(expected_path, err);
                if (!std.mem.eql(u8, &actual, expected_hash)) return diagnostic.record(expected_path, error.MovieHashMismatch);
            } else {
                directory.access(io, expected_path, .{}) catch |err| return diagnostic.record(expected_path, err);
            }
        }
    }
}

pub const s2_opening_movie_path = "video/s2-opening-source.zon";

pub fn checkS2OpeningMovie(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !void {
    return checkS2OpeningMovieWithOptions(allocator, io, directory, diagnostic, .{});
}

pub fn checkS2OpeningMovieWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !void {
    const Manifest = struct {
        schema: []const u8,
        selector: u8,
        lba: u32,
        raw_sectors: u32,
        raw_sha256: []const u8,
        native_stop_marker: u32,
        codec_frames: u32,
        fps: u16,
        width: u16,
        height: u16,
        sample_rate_hz: u32,
        pcm_sample_frames: u32,
        video_path: []const u8,
        video_sha256: []const u8,
        audio_path: []const u8,
        audio_sha256: []const u8,
    };
    const path = s2_opening_movie_path;
    const bytes = try read(allocator, io, directory, path, 4096, diagnostic);
    defer allocator.free(bytes);
    const manifest = zon_load.parseFromSlice(Manifest, allocator, bytes, .{}) catch |err| return diagnostic.record(path, err);
    defer manifest.deinit();
    const v = manifest.value;
    if (!std.mem.eql(u8, v.schema, "suikoden2-opening-movie/1") or
        (!options.allow_modified and (v.selector != 10 or v.lba != 179959 or
            v.raw_sectors != 23820 or !std.mem.eql(u8, v.raw_sha256, "14dfd9e0d418179d66c65b6401155126a339c392ecb5d5b841f22a078a820aaa") or
            v.native_stop_marker != 2377 or v.codec_frames != 2382 or v.fps != 15 or v.width != 320 or v.height != 224 or
            v.sample_rate_hz != 37800 or v.pcm_sample_frames != 5965344)))
        return diagnostic.record(path, error.InvalidMovieManifest);
    inline for (.{
        .{ "video/s2-opening.sjv", v.video_path, v.video_sha256 },
        .{ "video/s2-opening.wav", v.audio_path, v.audio_sha256 },
    }) |resource| {
        const expected_path, const declared_path, const expected_hash = resource;
        if (!std.mem.eql(u8, expected_path, declared_path)) return diagnostic.record(path, error.InvalidMoviePath);
        if (!options.allow_modified) {
            const actual = @import("journey_manifest").hashFile(directory, io, expected_path) catch |err| return diagnostic.record(expected_path, err);
            if (!std.mem.eql(u8, &actual, expected_hash)) return diagnostic.record(expected_path, error.MovieHashMismatch);
        } else {
            directory.access(io, expected_path, .{}) catch |err| return diagnostic.record(expected_path, err);
        }
    }
}

pub const s2_startup_logo_path = "startup_logo.zon";
pub const s2_logo_plane_path = "startup_logo.psx15";
pub const s2_logo_width = 320;
pub const s2_logo_height = 240;
pub const s2_logo_plane_bytes = s2_logo_width * s2_logo_height * 2;

pub fn checkS2StartupLogo(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !void {
    return checkS2StartupLogoWithOptions(allocator, io, directory, diagnostic, .{});
}

pub fn checkS2StartupLogoWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !void {
    const Manifest = struct {
        schema: []const u8,
        width: u16,
        height: u16,
        plane_path: []const u8,
        plane_sha256: []const u8,
    };
    const path = s2_startup_logo_path;
    const bytes = try read(allocator, io, directory, path, 4096, diagnostic);
    defer allocator.free(bytes);
    const manifest = zon_load.parseFromSlice(Manifest, allocator, bytes, .{}) catch |err| return diagnostic.record(path, err);
    defer manifest.deinit();
    const v = manifest.value;
    if (!std.mem.eql(u8, v.schema, "suikoden2-startup-logo/1") or v.width != s2_logo_width or v.height != s2_logo_height or
        !std.mem.eql(u8, v.plane_path, s2_logo_plane_path))
        return diagnostic.record(path, error.InvalidS2StartupLogoManifest);
    const file = directory.openFile(io, s2_logo_plane_path, .{}) catch |err| return diagnostic.record(s2_logo_plane_path, err);
    defer file.close(io);
    const len = file.length(io) catch |err| return diagnostic.record(s2_logo_plane_path, err);
    if (len != s2_logo_plane_bytes) return diagnostic.record(s2_logo_plane_path, error.InvalidS2StartupLogoPlane);
    if (!options.allow_modified) {
        const actual = @import("journey_manifest").hashFile(directory, io, s2_logo_plane_path) catch |err| return diagnostic.record(s2_logo_plane_path, err);
        if (!std.mem.eql(u8, &actual, v.plane_sha256)) return diagnostic.record(s2_logo_plane_path, error.S2StartupLogoHashMismatch);
    }
}

fn expand5(v: u5) u8 {
    const n: u8 = v;
    return (n << 3) | (n >> 2);
}

pub fn loadS2StartupLogoRgba(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir) ![]u8 {
    const plane = try directory.readFileAlloc(io, s2_logo_plane_path, allocator, .limited(s2_logo_plane_bytes + 1));
    defer allocator.free(plane);
    if (plane.len != s2_logo_plane_bytes) return error.InvalidS2StartupLogoPlane;
    const out = try allocator.alloc(u8, s2_logo_width * s2_logo_height * 4);
    for (0..s2_logo_width * s2_logo_height) |i| {
        const word = std.mem.readInt(u16, plane[2 * i ..][0..2], .little);
        out[4 * i ..][0..4].* = .{ expand5(@truncate(word)), expand5(@truncate(word >> 5)), expand5(@truncate(word >> 10)), 255 };
    }
    return out;
}

// One owner; state borrows these values and must end before deinit.
pub const Bundle = struct {
    arena: *std.heap.ArenaAllocator,
    save_content_hashes: ?*journey.SaveContentHashes = null,
    package: field.Package,
    combat: battle.Content,
    data: journey.Data,
    items: field.items.Rules,
    // Original S1 UID catalogue; never used to address a native S2 bank.
    shared_item_catalogue: ?shared_catalogue.Packet,
    s2_merchants: ?*const merchants.Packet = null,
    /// Read-only, disc-sourced identity tables, never the owned Journey party.
    s2_roster: ?*const roster_sources.Packet = null,
    s2_initial_party: ?*const start_party.Packet = null,
    /// Original candidate graph; never a runtime exit or travel-authority substitute.
    s2_route_graph: ?*const route_graph.Packet = null,
    s2_item_catalogue: ?*const s2_catalogue.Packet = null,
    inn: field.inn.Rules,
    ui: ?ui_font.Font = null,
    field_locale: ?localization.Locale = null,
    battle_host: ?*battle.IntegrationHost = null,
    spell_scenes: ?*const battle.spell_scene.Packet = null,
    unite_actors: ?*const battle.actor_host.Bundle = null,
    room_battles: ?*BattleRooms = null,
    s1_story_events: ?*const s1_story_runtime.Packet = null,
    s2_events: ?*const s2_event_runtime.Packet = null,
    s2_effect_asset: ?s2_event_runtime.EffectAsset = null,
    s2_program_package: ?*const s2_staging.Package = null,
    // Advisory statement from a consistent Journey/seed export, not an
    // authentication signature or authority to synthesize title/gameplay.
    s2_retail_start_origin: bool = false,
    // Authenticated package data only. Neither an S1 war session nor permission to start one.
    s2_war_plans: ?*const journey.war.s2.Packet = null,
    s2_duel_programs: ?*const journey.duel.s2.Packet = null,
    dice_host: ?*optional_games.Host = null,
    teleport_catalogue: ?*const journey.travel.teleport.catalogue.Loaded = null,
    dice_model: ?*const dice_presentation.Packet = null,
    duel_art: ?duel_presentation.Packet = null,
    crossing_art: ?*const world_view.Data = null,
    boat_data: ?*const journey.travel.BoatData = null,
    region_bgm: ?audio_route.RegionBgmContent = null,

    pub fn load(backing: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !Bundle {
        return loadWithFormat(backing, io, directory, diagnostic, .native_only, .{});
    }

    pub fn loadNative(backing: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !Bundle {
        return loadWithFormat(backing, io, directory, diagnostic, .native_only, .{});
    }

    pub fn loadWithOptions(backing: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !Bundle {
        return loadWithFormat(backing, io, directory, diagnostic, .native_only, options);
    }

    fn readAudioManifest(
        comptime format: ArtifactFormat,
        directory: std.Io.Dir,
        io: std.Io,
        allocator_in: std.mem.Allocator,
        path: []const u8,
        max_bytes: usize,
    ) ![]u8 {
        _ = format;
        return audio_route.readNativeManifest(directory, io, allocator_in, path, max_bytes);
    }

    fn validateRequiredBattleSounds(
        backing: std.mem.Allocator,
        content_allocator: std.mem.Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        combat_value: battle.Content,
        diagnostic: *Diagnostic,
        comptime format: ArtifactFormat,
        allow_modified: bool,
    ) !void {
        if (combat_value.required_sound_cues.len == 0) return;
        const sound_path = audio_route.SoundContent.manifest_path;
        const bytes = readAudioManifest(format, directory, io, content_allocator, sound_path, audio_route.SoundContent.max_bytes) catch |err| return diagnostic.record(sound_path, err);
        const sounds = audio_route.loadSounds(content_allocator, bytes) catch |err| return diagnostic.record(sound_path, err);
        for (combat_value.required_sound_cues) |id| {
            const index = sounds.value.cueIndex(id) orelse return diagnostic.record(sound_path, error.MissingBattleSoundCue);
            const cue = sounds.value.cues[index];
            const path = try std.fs.path.join(content_allocator, &.{ "audio/sfx", cue.path });
            if (allow_modified) {
                directory.access(io, path, .{}) catch |err| return diagnostic.record(path, err);
            } else {
                const wave = try read(backing, io, directory, path, @as(usize, cue.frames) * 4 + 44, diagnostic);
                defer backing.free(wave);
                if (!cue.matches(wave)) return diagnostic.record(path, error.BattleSoundResourceMismatch);
            }
        }
    }

    fn validateRoomBattleBindings(
        backing: std.mem.Allocator,
        content_allocator: std.mem.Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        file_path: []const u8,
        rooms: *const BattleRooms,
        package_value: field.Package,
        data_value: journey.Data,
        combat_value: battle.Content,
        shared_items_value: ?shared_catalogue.Packet,
        ui: ?ui_font.Font,
        ui_path: []const u8,
        diagnostic: *Diagnostic,
        comptime format: ArtifactFormat,
        allow_modified: bool,
    ) !void {
        if (rooms.opening_route) |route| for (route.initial_party) |id| {
            if (combat_value.partyProfile(id) == null)
                return diagnostic.record(file_path, error.UnknownOpeningPartyMember);
        };
        var sounds: ?audio_route.SoundContent = null;
        var field_audio_checked = false;
        var has_headquarters_audio = false;
        var has_founding_audio = false;
        var has_infiltration_audio = false;
        var has_mansion_audio = false;
        var has_wheel_audio = false;
        for (rooms.bindings) |binding| {
            for (binding.content.programs) |program| for (program.commands) |command| {
                if (command.kind == .field_music and !field_audio_checked) {
                    const manifest = audio_route.FieldContent.manifest_path;
                    const raw = readAudioManifest(format, directory, io, content_allocator, manifest, 4096) catch |err| return diagnostic.record(manifest, err);
                    const packet = audio_route.loadField(content_allocator, raw) catch |err| return diagnostic.record(manifest, err);
                    has_headquarters_audio = packet.value.get(.headquarters) != null;
                    has_founding_audio = packet.value.get(.founding) != null;
                    has_infiltration_audio = packet.value.get(.infiltration) != null;
                    has_mansion_audio = packet.value.get(.mansion) != null;
                    has_wheel_audio = packet.value.get(.wheel) != null;
                    for (packet.value.tracks) |track| {
                        const path = try std.fs.path.join(content_allocator, &.{ "audio", track.path });
                        if (allow_modified) {
                            directory.access(io, path, .{}) catch |err| return diagnostic.record(path, err);
                        } else {
                            const wave = try read(backing, io, directory, path, @as(usize, track.frames) * 4 + 44, diagnostic);
                            defer backing.free(wave);
                            if (!track.matches(wave)) return diagnostic.record(path, error.FieldAudioResourceMismatch);
                        }
                    }
                    field_audio_checked = true;
                }
                if (command.kind == .field_music and command.music == .headquarters and !has_headquarters_audio) return diagnostic.record(audio_route.FieldContent.manifest_path, error.MissingFieldMusic);
                if (command.kind == .field_music and command.music == .founding and !has_founding_audio) return diagnostic.record(audio_route.FieldContent.manifest_path, error.MissingFieldMusic);
                if (command.kind == .field_music and command.music == .infiltration and !has_infiltration_audio) return diagnostic.record(audio_route.FieldContent.manifest_path, error.MissingFieldMusic);
                if (command.kind == .field_music and command.music == .wheel and !has_wheel_audio) return diagnostic.record(audio_route.FieldContent.manifest_path, error.MissingFieldMusic);
                if (command.kind == .field_music and command.music == .mansion and !has_mansion_audio) return diagnostic.record(audio_route.FieldContent.manifest_path, error.MissingFieldMusic);
                if (command.kind == .auto_route and command.value != 255) journey.travel.validateContent(package_value, binding, program) catch |err| return diagnostic.record(file_path, err);
                if (command.kind == .battle and !data_value.isSpecialBattleId(command.battle.?) and journey_battle.encounterIndex(combat_value, command.battle.?) == null)
                    return diagnostic.record(file_path, error.UnknownEncounter);
                const implicit_window = command.kind == .open_box or command.kind == .open_fixed_box;
                if (command.kind == .play_sound or implicit_window) {
                    const sound_manifest = audio_route.SoundContent.manifest_path;
                    if (sounds == null) {
                        const raw = readAudioManifest(format, directory, io, content_allocator, sound_manifest, audio_route.SoundContent.max_bytes) catch |err| return diagnostic.record(sound_manifest, err);
                        sounds = (audio_route.loadSounds(content_allocator, raw) catch |err| return diagnostic.record(sound_manifest, err)).value;
                    }
                    if (sounds.?.cueIndex(if (implicit_window) audio_route.SoundContent.window_open else command.cue.?) == null)
                        return diagnostic.record(sound_manifest, error.MissingFieldSoundCue);
                }
                if (command.kind == .party_load or command.kind == .advance_character) {
                    if (combat_value.partyProfile(command.character.?) == null) return diagnostic.record(file_path, error.UnknownFieldEventPartyMember);
                    if (combat_value.systems == null) return diagnostic.record(file_path, error.InvalidSystems);
                }
                if (command.kind == .rune_grant) {
                    const profile = combat_value.partyProfile(command.character.?) orelse return diagnostic.record(file_path, error.UnknownRuneRecipient);
                    const rules = combat_value.systems orelse return diagnostic.record(file_path, error.UnknownStoryRune);
                    const rune = rules.runeIndex(command.rune.?) orelse return diagnostic.record(file_path, error.UnknownStoryRune);
                    if (!rules.runes[rune].allows(profile.id)) return diagnostic.record(file_path, error.IncompatibleRune);
                    if (profile.rune_locked and (profile.rune == null or !std.mem.eql(u8, profile.rune.?, command.rune.?)))
                        return diagnostic.record(file_path, error.RuneLocked);
                }
                if (command.kind == .inventory_edit) {
                    if (combat_value.partyProfile(command.character.?) == null) return diagnostic.record(file_path, error.UnknownItemRecipient);
                    const edit = command.inventory.?;
                    for ([_]?[]const u8{ edit.give, edit.take }) |name| if (name) |id| {
                        if (std.meta.stringToEnum(field.items.Id, id) == null) return diagnostic.record(file_path, error.UnknownStoryItem);
                    };
                }
                if (command.kind == .warehouse_deposit and combat_value.partyProfile(command.character.?) == null)
                    return diagnostic.record(file_path, error.UnknownItemRecipient);
                if (command.kind == .shared_inventory_edit) {
                    const edit = command.inventory.?;
                    for ([_]?[]const u8{ edit.give, edit.take }) |name| if (name) |id| {
                        const catalogue = shared_items_value orelse return diagnostic.record(file_path, error.MissingSharedItemCatalogue);
                        _ = shared_catalogue.sharedKey(catalogue, id) catch |err| return diagnostic.record(file_path, err);
                    };
                }
            };
            if (binding.dialogue.anchors.len != 0 or binding.dialogue.texts.len != 0) {
                const font = ui orelse return diagnostic.record(ui_path, error.MissingUiFont);
                if (!font.isUtf8()) {
                    for (binding.dialogue.texts) |entry| for (entry.tokens) |token| {
                        const text = if (token.kind == .player_name) name: {
                            const hero = combat_value.partyProfile("hero") orelse return diagnostic.record(file_path, error.MissingSourcePartyIdentity);
                            break :name hero.name;
                        } else token.text orelse continue;
                        var chars = (std.unicode.Utf8View.init(text) catch return diagnostic.record(ui_path, error.MissingOpeningGlyph)).iterator();
                        while (chars.nextCodepointSlice()) |ch| if (font.fieldGlyph(ch) == null) return diagnostic.record(ui_path, error.MissingOpeningGlyph);
                    };
                }
            }
        }
    }

    fn loadDicePresentation(
        backing: std.mem.Allocator,
        content_allocator: std.mem.Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        needs_dice_model: bool,
        diagnostic: *Diagnostic,
        comptime format: ArtifactFormat,
        allow_modified: bool,
    ) !?*const dice_presentation.Packet {
        if (!needs_dice_model) return null;
        const dice_file = try readOptionalArtifact(content_allocator, io, directory, "dice/presentation", 128 * 1024, diagnostic, format);
        if (dice_file == null) {
            const audio_path = audio_route.DiceContent.manifest_path;
            if (readAudioManifest(format, directory, io, content_allocator, audio_path, 4096)) |raw| {
                content_allocator.free(raw);
                return diagnostic.record(format.missingPath("dice/presentation"), error.MissingDicePresentation);
            } else |err| {
                if (err != error.FileNotFound) return diagnostic.record(audio_path, err);
            }
            return null;
        }
        const file = dice_file.?;
        const sound_path = audio_route.SoundContent.manifest_path;
        const sound_bytes = readAudioManifest(format, directory, io, content_allocator, sound_path, audio_route.SoundContent.max_bytes) catch |err| return diagnostic.record(sound_path, err);
        const sounds = audio_route.loadSounds(content_allocator, sound_bytes) catch |err| return diagnostic.record(sound_path, err);
        for ([_]u16{ audio_route.SoundContent.dice_box_open, audio_route.SoundContent.dice_win, audio_route.SoundContent.dice_landing }) |id| {
            const index = sounds.value.cueIndex(id) orelse return diagnostic.record(sound_path, error.MissingDiceSoundCue);
            const cue = sounds.value.cues[index];
            const bank: u8 = if (id == audio_route.SoundContent.dice_landing) 2 else 0;
            if (cue.bank != bank) return diagnostic.record(sound_path, error.InvalidDiceSoundBank);
            const cue_path = try std.fs.path.join(content_allocator, &.{ "audio/sfx", cue.path });
            if (allow_modified) {
                directory.access(io, cue_path, .{}) catch |err| return diagnostic.record(cue_path, err);
            } else {
                const cue_wave = try read(backing, io, directory, cue_path, @as(usize, cue.frames) * 4 + 44, diagnostic);
                defer backing.free(cue_wave);
                if (!cue.matches(cue_wave)) return diagnostic.record(cue_path, error.DiceAudioResourceMismatch);
            }
        }
        const dice_audio_path = audio_route.DiceContent.manifest_path;
        const audio_bytes = readAudioManifest(format, directory, io, content_allocator, dice_audio_path, 4096) catch |err| return diagnostic.record(dice_audio_path, err);
        const audio_packet = audio_route.loadDice(content_allocator, audio_bytes) catch |err| return diagnostic.record(audio_route.DiceContent.manifest_path, err);
        for (audio_packet.value.tracks) |track| {
            const audio_path = try std.fs.path.join(content_allocator, &.{ "audio", track.path });
            if (allow_modified) {
                directory.access(io, audio_path, .{}) catch |err| return diagnostic.record(audio_path, err);
            } else {
                const wave = try read(backing, io, directory, audio_path, @as(usize, track.frames) * 4 + 44, diagnostic);
                defer backing.free(wave);
                if (!track.matches(wave)) return diagnostic.record(audio_path, error.DiceAudioResourceMismatch);
            }
        }
        const parsed = dice_presentation.load(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err);
        const model_packet = try content_allocator.create(dice_presentation.Packet);
        model_packet.* = parsed.value;
        return model_packet;
    }

    fn loadCrossingTravel(
        backing: std.mem.Allocator,
        content_allocator: std.mem.Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        package_value: field.Package,
        diagnostic: *Diagnostic,
        comptime format: ArtifactFormat,
        allow_modified: bool,
    ) !struct { crossing_art: ?*world_view.Data = null, boat_data: ?*journey.travel.BoatData = null } {
        if (package_value.roomIndex(journey.travel.source.world_room) == null) return .{};
        try journey.travel.validatePackage(package_value);
        const file = try readArtifact(content_allocator, io, directory, "travel/crossing", 1024 * 1024, diagnostic, format);
        const parsed = world_view.load(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err);
        if (!parsed.value.isCrossing()) return diagnostic.record(file.path, error.InvalidWorldArt);
        const png = try read(backing, io, directory, parsed.value.atlas, 4 * 1024 * 1024, diagnostic);
        defer backing.free(png);
        if (!allow_modified) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
            const hex = std.fmt.bytesToHex(digest, .lower);
            if (!std.mem.eql(u8, &hex, parsed.value.atlas_sha256.?)) return diagnostic.record(parsed.value.atlas, error.CrossingArtMismatch);
        }
        const crossing_art = try content_allocator.create(world_view.Data);
        crossing_art.* = parsed.value;
        const water = try journey.travel.loadBoatData(content_allocator, journey.travel.boat_zon);
        const boat_data = try content_allocator.create(journey.travel.BoatData);
        boat_data.* = water.value;
        return .{ .crossing_art = crossing_art, .boat_data = boat_data };
    }

    fn loadDuelPresentation(
        backing: std.mem.Allocator,
        content_allocator: std.mem.Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        ui: ?ui_font.Font,
        ui_path: []const u8,
        diagnostic: *Diagnostic,
        comptime format: ArtifactFormat,
        allow_modified: bool,
    ) !?duel_presentation.Packet {
        const file = (try readOptionalArtifact(content_allocator, io, directory, "duel/presentation", 2 * 1024 * 1024, diagnostic, format)) orelse return null;
        const parsed = zon_load.parseWire(duel_presentation.Packet, content_allocator, file.bytes, .{}) catch |err| return diagnostic.record(file.path, err);
        const value = parsed.value;
        const rules_file = try readOptionalArtifact(backing, io, directory, "duel/rules", 256 * 1024, diagnostic, format);
        defer if (rules_file) |rf| backing.free(rf.bytes);
        const rules = if (rules_file) |rf|
            (journey.duel.load(backing, rf.bytes) catch |err| return diagnostic.record(rf.path, err))
        else
            try journey.duel.load(backing, journey.duel.content_zon);
        defer rules.deinit();
        value.validate(rules.value) catch |err| return diagnostic.record(file.path, err);
        if (ui) |font| if (!font.isUtf8()) for (rules.value.duels) |match| {
            for (match.cues) |row| for (row) |cue| {
                var chars = (std.unicode.Utf8View.init(cue) catch return diagnostic.record(ui_path, error.MissingDuelGlyph)).iterator();
                while (chars.nextCodepointSlice()) |ch| if (!(ch.len == 1 and ch[0] == '\n') and font.fieldGlyph(ch) == null)
                    return diagnostic.record(ui_path, error.MissingDuelGlyph);
            };
            for (match.fighters) |fighter| {
                var chars = (std.unicode.Utf8View.init(fighter.name) catch return diagnostic.record(ui_path, error.MissingDuelGlyph)).iterator();
                while (chars.nextCodepointSlice()) |ch| if (font.fieldGlyph(ch) == null)
                    return diagnostic.record(ui_path, error.MissingDuelGlyph);
            }
        };
        const png = try read(backing, io, directory, duel_presentation.atlas_path, 16 * 1024 * 1024, diagnostic);
        defer backing.free(png);
        if (!allow_modified) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
            const hex = std.fmt.bytesToHex(digest, .lower);
            if (!std.mem.eql(u8, &hex, value.atlas_sha256)) return diagnostic.record(duel_presentation.atlas_path, error.DuelAtlasMismatch);
        }
        return value;
    }

    fn loadWithFormat(backing: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, comptime format: ArtifactFormat, options: LoadOptions) !Bundle {
        diagnostic.* = .{};
        // Keep allocator handles stable even when the returned bundle moves.
        const arena = try backing.create(std.heap.ArenaAllocator);
        arena.* = .init(backing);
        errdefer {
            arena.deinit();
            backing.destroy(arena);
        }
        const content_allocator = arena.allocator();
        const package = room: {
            const file = try readArtifact(backing, io, directory, "room", field.Package.max_file_size, diagnostic, format);
            defer backing.free(file.bytes);
            break :room field.loadWithScratch(content_allocator, backing, file.bytes) catch |err| return diagnostic.record(file.path, err);
        };
        const combat_file = try readArtifact(content_allocator, io, directory, "battle/trial", battle.Content.max_file_size, diagnostic, format);
        const combat = battle.load(content_allocator, combat_file.bytes) catch |err| return diagnostic.record(combat_file.path, err);
        const journey_file = try readArtifact(content_allocator, io, directory, "journey", journey.Data.max_file_size, diagnostic, format);
        const data = journey.load(content_allocator, journey_file.bytes, package.value, combat.value) catch |err| return diagnostic.record(journey_file.path, err);
        if (format == .native_only and !std.mem.eql(u8, data.value.battle, combat_file.path)) return diagnostic.record(journey_file.path, error.InvalidJourney);
        const full_campaign = !data.value.isSuikoden2() and data.value.encounters.len == 0;
        const region_path = audio_route.RegionBgmContent.manifest_path;
        const region_bytes = readAudioManifest(format, directory, io, content_allocator, region_path, audio_route.RegionBgmContent.max_bytes) catch |err| switch (err) {
            error.FileNotFound => null,
            else => return diagnostic.record(region_path, err),
        };
        const region_bgm = if (region_bytes) |bytes|
            (audio_route.loadRegionBgm(content_allocator, bytes) catch |err| return diagnostic.record(region_path, err)).value
        else
            null;
        const items_file = if (!data.value.isSuikoden2())
            (try readOptionalArtifact(content_allocator, io, directory, "services/items", 512 * 1024, diagnostic, format)) orelse
                try readOptionalArtifact(content_allocator, io, directory, "items", 512 * 1024, diagnostic, format)
        else
            try readOptionalArtifact(content_allocator, io, directory, "items", 512 * 1024, diagnostic, format);
        const items = if (items_file) |file|
            (field.items.load(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err))
        else
            (field.items.load(content_allocator, field.items.zon) catch |err| return diagnostic.record("embedded items.zon", err));
        const s2_origin: S2OriginEvidence = if (data.value.isSuikoden2())
            try readS2Origin(backing, content_allocator, io, directory, journey_file.bytes, data.value.new_game_sha256, diagnostic, options.allow_modified)
        else
            .{};
        // Retain the old S1 ledger/embedding path for S1 and for older or
        // preview bundles. A native catalogue and S1 UIDs are not substitutes.
        const shared_items: ?shared_catalogue.Packet = if (s2_origin.item_stamp == null) shared: {
            const file = try readOptionalArtifact(content_allocator, io, directory, "item_shared_ledger", 512 * 1024, diagnostic, format);
            if (file) |f| break :shared (shared_catalogue.load(content_allocator, f.bytes) catch |err| return diagnostic.record(f.path, err)).value;
            break :shared (shared_catalogue.load(content_allocator, policies.item_ledger.zon) catch |err| return diagnostic.record("embedded item_shared_ledger.zon", err)).value;
        } else null;
        const inn_file = (try readOptionalArtifact(content_allocator, io, directory, "services/inn", 64 * 1024, diagnostic, format)) orelse
            try readOptionalArtifact(content_allocator, io, directory, "inn", 64 * 1024, diagnostic, format);
        const inn_rules = if (inn_file) |file|
            (zon_load.parseWire(field.inn.Rules, content_allocator, file.bytes, .{}) catch |err| return diagnostic.record(file.path, err)).value
        else
            field.inn.embedded();
        const ui_file = try readOptionalArtifact(content_allocator, io, directory, "ui", 256 * 1024, diagnostic, format);
        const ui_path = if (ui_file) |file| file.path else format.missingPath("ui");
        var field_locale: ?localization.Locale = null;
        var ui = if (ui_file) |file| (ui_font.load(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err)).value else null;
        const scene_file: ?Artifact = if (full_campaign)
            try readArtifact(content_allocator, io, directory, "battle/spells", battle.spell_scene.max_file_size, diagnostic, format)
        else
            try readOptionalArtifact(content_allocator, io, directory, "battle/spells", battle.spell_scene.max_file_size, diagnostic, format);
        var spell_scenes: ?*battle.spell_scene.Packet = null;
        if (scene_file) |file| {
            const parsed = battle.spell_scene.load(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err);
            if (full_campaign) {
                const rules = combat.value.systems orelse return diagnostic.record(combat_file.path, error.InvalidSystems);
                for (rules.spells) |spell| {
                    if (parsed.value.indexOf(spell.id) == null) return diagnostic.record(file.path, error.MissingSpellProgram);
                }
            }
            spell_scenes = try content_allocator.create(battle.spell_scene.Packet);
            spell_scenes.?.* = parsed.value;
        }
        const unite_file: ?Artifact = if (full_campaign)
            try readArtifact(content_allocator, io, directory, "battle/unites", 16 * 1024 * 1024, diagnostic, format)
        else
            try readOptionalArtifact(content_allocator, io, directory, "battle/unites", 16 * 1024 * 1024, diagnostic, format);
        var unite_actors: ?*battle.actor_host.Bundle = null;
        if (unite_file) |file| {
            const parsed = battle.actor_host.loadBundle(content_allocator, file.bytes) catch |err| return diagnostic.record(file.path, err);
            unite_actors = try content_allocator.create(battle.actor_host.Bundle);
            unite_actors.?.* = parsed.value;
        }
        try validateRequiredBattleSounds(backing, content_allocator, io, directory, combat.value, diagnostic, format, options.allow_modified);
        const event_file: ?Artifact = if (full_campaign)
            try readArtifact(backing, io, directory, "battle/field_events", BattleRooms.max_bytes, diagnostic, format)
        else
            try readOptionalArtifact(backing, io, directory, "battle/field_events", BattleRooms.max_bytes, diagnostic, format);
        const room_battles = if (event_file) |file| rooms: {
            defer backing.free(file.bytes);
            const rooms = BattleRooms.openWithScratch(content_allocator, backing, file.bytes, package.value) catch |err| return diagnostic.record(file.path, err);
            var locale_path: []const u8 = undefined;
            field_locale = localization.load(content_allocator, backing, io, directory, file.bytes, rooms, &ui, &locale_path) catch |err| return diagnostic.record(locale_path, err);
            try validateRoomBattleBindings(backing, content_allocator, io, directory, file.path, rooms, package.value, data.value, combat.value, shared_items, ui, ui_path, diagnostic, format, options.allow_modified);
            break :rooms rooms;
        } else null;
        var dice_host: ?*optional_games.Host = null;
        var teleport_catalogue: ?*journey.travel.teleport.catalogue.Loaded = null;
        var needs_dice_model = false;
        if (room_battles) |rooms| {
            for (rooms.bindings) |binding| for (binding.content.programs) |program| for (program.commands) |command| {
                const service = command.facility;
                if (service == .teleport and teleport_catalogue == null) {
                    teleport_catalogue = try content_allocator.create(journey.travel.teleport.catalogue.Loaded);
                    teleport_catalogue.?.* = try journey.travel.loadTeleport(content_allocator);
                }
                if (command.kind != .fixed_dice and service != .cup_game and service != .card_game) continue;
                needs_dice_model = needs_dice_model or command.kind == .fixed_dice;
                if (dice_host == null) {
                    const embedded = @import("hq_data").optional_games;
                    const rules = optional_games.contracts.Contracts.native;
                    dice_host = try content_allocator.create(optional_games.Host);
                    dice_host.?.* = try optional_games.Host.init(content_allocator, embedded.zon, .{}, rules);
                }
                if (service == .cup_game or service == .card_game) {
                    _ = journey.side_games.caller(dice_host.?.*, binding, program.entity, service.?) catch |err|
                        return diagnostic.record(event_file.?.path, err);
                }
            };
        }
        const dice_model = try loadDicePresentation(backing, content_allocator, io, directory, needs_dice_model, diagnostic, format, options.allow_modified);
        const crossing = try loadCrossingTravel(backing, content_allocator, io, directory, package.value, diagnostic, format, options.allow_modified);
        const duel_art = try loadDuelPresentation(backing, content_allocator, io, directory, ui, ui_path, diagnostic, format, options.allow_modified);
        if (room_battles) |bindings| for (bindings.bindings) |binding| {
            for (binding.content.programs) |program| for (program.commands) |command| {
                if (command.facility == .music_player and (region_bgm == null or region_bgm.?.jukebox.len == 0))
                    return diagnostic.record(region_path, error.MissingJukeboxPlaylist);
            };
        };
        var s2_events_hash: ?[64]u8 = null;
        const s1_story_events: ?*const s1_story_runtime.Packet = if (!data.value.isSuikoden2()) blk: {
            const s1_file = (try readOptionalArtifact(content_allocator, io, directory, "s1_story_events", s1_story_runtime.max_bytes, diagnostic, format)) orelse break :blk null;
            const parsed = s1_story_runtime.load(content_allocator, s1_file.bytes) catch |err| return diagnostic.record(s1_file.path, err);
            const ptr = try content_allocator.create(s1_story_runtime.Packet);
            ptr.* = parsed.value;
            break :blk ptr;
        } else null;
        const s2_events: ?*const s2_event_runtime.Packet = if (data.value.isSuikoden2()) blk: {
            const s2_file = (try readOptionalArtifact(content_allocator, io, directory, "s2_events", s2_event_runtime.max_bytes, diagnostic, format)) orelse break :blk null;
            if (s2_origin.merchant_stamp != null or s2_origin.roster_stamp != null or s2_origin.route_stamp != null) {
                var digest: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(s2_file.bytes, &digest, .{});
                s2_events_hash = std.fmt.bytesToHex(digest, .lower);
            }
            const parsed = s2_event_runtime.load(content_allocator, s2_file.bytes) catch |err| return diagnostic.record(s2_file.path, err);
            // A pan table is for source-qualified retail scopes only;
            // route evidence also binds this event packet's digest and scope.
            if (parsed.value.camera_pans != null and (!s2_origin.retail or s2_origin.route_stamp == null))
                return diagnostic.record(s2_file.path, error.S2CameraPanRequiresNativeSource);
            if (parsed.value.actor_paths != null) {
                if (!s2_origin.retail or s2_origin.route_stamp == null)
                    return diagnostic.record(s2_file.path, error.S2ActorPathsRequireNativeSource);
                for (parsed.value.rooms) |r| if (r.actor_ground) |g| {
                    const index = package.value.roomIndex(r.room_id) orelse return diagnostic.record(s2_file.path, error.InvalidS2ActorGround);
                    if (!g.matches(package.value.rooms[index])) return diagnostic.record(s2_file.path, error.InvalidS2ActorGround);
                };
            }
            const ptr = try content_allocator.create(s2_event_runtime.Packet);
            ptr.* = parsed.value;
            break :blk ptr;
        } else null;
        const effect_asset: ?s2_event_runtime.EffectAsset = if (s2_events) |events| asset: {
            if (events.actor_effects != null and (!s2_origin.retail or s2_origin.route_stamp == null or events.actor_paths == null))
                return diagnostic.record("s2_events.zon", error.S2ActorEffectRequiresNativeSource);
            const mat = if (events.effect_art) |*m| m else break :asset null;
            const art = s2_event_runtime.program.effect_art;
            const bytes = readRaw(content_allocator, io, directory, art.path, 2 * 1024 * 1024) catch |e| return diagnostic.record(art.path, e);
            break :asset s2_event_runtime.EffectAsset.bind(mat, bytes) catch |e| return diagnostic.record(art.path, e);
        } else null;
        const disc = if (!options.allow_modified and (s2_origin.war_stamp != null or s2_origin.duel_stamp != null or s2_origin.item_stamp != null or s2_origin.roster_stamp != null or s2_origin.route_stamp != null))
            try readS2ProgramDisc(backing, io, directory, diagnostic, format, if (s2_origin.war_stamp != null) error.S2WarDiscSourceMismatch else if (s2_origin.duel_stamp != null) error.S2DuelDiscSourceMismatch else if (s2_origin.item_stamp != null) error.S2ItemDiscSourceMismatch else if (s2_origin.roster_stamp != null) error.S2RosterDiscSourceMismatch else error.S2RouteDiscMismatch, s2_origin.regional_items)
        else if (options.allow_modified and (s2_origin.war_stamp != null or s2_origin.duel_stamp != null or s2_origin.item_stamp != null or s2_origin.roster_stamp != null or s2_origin.route_stamp != null))
            readS2ProgramDisc(backing, io, directory, diagnostic, format, error.S2RouteDiscMismatch, true) catch @as([64]u8, @splat('0'))
        else
            null;
        const s2_war_plans = if (s2_origin.war_stamp) |stamp|
            try loadS2WarPlans(backing, content_allocator, io, directory, diagnostic, format, stamp, disc.?, s2_origin.regional_items, options.allow_modified)
        else
            null;
        const s2_duel_programs = if (s2_origin.duel_stamp) |stamp|
            try loadS2DuelPrograms(backing, content_allocator, io, directory, diagnostic, format, stamp, disc.?, s2_origin.regional_items, options.allow_modified)
        else
            null;
        const native_items = if (s2_origin.item_stamp) |stamp|
            try loadS2ItemCatalogue(backing, content_allocator, io, directory, diagnostic, format, stamp, disc.?, s2_origin.regional_items, options.allow_modified)
        else
            null;
        const scene_source: ?Artifact = if (s2_origin.merchant_stamp != null or s2_origin.roster_stamp != null or s2_origin.route_stamp != null)
            try readArtifact(backing, io, directory, "s2_scene_sources", merchants.scene_max, diagnostic, format)
        else
            null;
        defer if (scene_source) |ledger| backing.free(ledger.bytes);
        const native_merchants = if (s2_origin.merchant_stamp) |stamp| blk: {
            const item_catalogue = native_items orelse return diagnostic.record("s2_provenance.zon", error.S2MerchantsRequireNativeItems);
            const ev = s2_events orelse return diagnostic.record("s2_events.zon", error.S2MerchantsRequireNativeField);
            const file = try readArtifact(backing, io, directory, "services/s2_merchants", merchants.max_bytes, diagnostic, format);
            defer backing.free(file.bytes);
            const p = (if (options.allow_modified)
                merchants.loadModified(content_allocator, backing, file.bytes, scene_source.?.bytes, ev, item_catalogue)
            else if (s2_origin.regional_items)
                merchants.loadRegional(content_allocator, backing, file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev, item_catalogue)
            else
                merchants.load(content_allocator, backing, file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev, item_catalogue)) catch |err| return diagnostic.record(file.path, err);
            const out = try content_allocator.create(merchants.Packet);
            out.* = p.value;
            break :blk out;
        } else null;
        const native_roster = if (s2_origin.roster_stamp) |stamp| blk: {
            const ev = s2_events orelse return diagnostic.record("s2_events.zon", error.S2RosterRequiresNativeField);
            const data_file = try readArtifact(backing, io, directory, "s2_roster", roster_sources.max_bytes, diagnostic, format);
            defer backing.free(data_file.bytes);
            const p = (if (options.allow_modified)
                roster_sources.loadModified(content_allocator, backing, data_file.bytes, scene_source.?.bytes, ev)
            else if (s2_origin.regional_items)
                roster_sources.loadRegional(content_allocator, backing, data_file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev)
            else
                roster_sources.load(content_allocator, backing, data_file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev)) catch |err| return diagnostic.record(data_file.path, err);
            const ptr = try content_allocator.create(roster_sources.Packet);
            ptr.* = p.value;
            break :blk ptr;
        } else null;
        const initial_party = if (s2_origin.initial_party_stamp) |stamp| blk: {
            const file = try readArtifact(backing, io, directory, start_party.path, start_party.max_bytes, diagnostic, format);
            defer backing.free(file.bytes);
            const p = (if (options.allow_modified)
                start_party.loadModified(content_allocator, file.bytes, native_roster.?, native_items.?)
            else if (s2_origin.regional_items) blk_r: {
                const seed_hash = data.value.new_game_sha256 orelse return diagnostic.record(file.path, error.S2SharedHeroMismatch);
                break :blk_r start_party.loadRegional(content_allocator, file.bytes, &stamp, seed_hash, native_roster.?, native_items.?);
            } else blk_s: {
                const seed_hash = data.value.new_game_sha256 orelse return diagnostic.record(file.path, error.S2SharedHeroMismatch);
                break :blk_s start_party.load(content_allocator, file.bytes, &stamp, seed_hash, native_roster.?, native_items.?);
            }) catch |err| return diagnostic.record(file.path, err);
            // Use the same schema/geometry gate as Boot. Preserve the native
            // bag and gear alongside it, never create an S1 inventory stack.
            const raw = try readArtifact(backing, io, directory, "new_game", new_game.Config.max_bytes, diagnostic, format);
            defer backing.free(raw.bytes);
            if (!options.allow_modified) {
                const seed_hash = data.value.new_game_sha256 orelse return diagnostic.record(file.path, error.S2SharedHeroMismatch);
                new_game.verifyCanonicalFor(raw.bytes, seed_hash) catch |err| return diagnostic.record(raw.path, err);
            }
            const shared = new_game.load(backing, raw.bytes, package.value) catch |err| return diagnostic.record(raw.path, err);
            defer shared.deinit();
            if (!options.allow_modified) {
                p.value.checkProjection(shared.value) catch |err| return diagnostic.record(raw.path, err);
            }
            const ptr = try content_allocator.create(start_party.Packet);
            ptr.* = p.value;
            break :blk ptr;
        } else null;
        const routes = if (s2_origin.route_stamp) |stamp| blk: {
            const ev = s2_events orelse return diagnostic.record("s2_events.zon", error.S2RouteRequiresNativeField);
            const file = try readArtifact(backing, io, directory, "s2_route_graph", route_graph.max_bytes, diagnostic, format);
            defer backing.free(file.bytes);
            const graph = (if (options.allow_modified)
                route_graph.loadModified(content_allocator, backing, file.bytes, scene_source.?.bytes, ev, package.value.rooms)
            else if (s2_origin.regional_items)
                route_graph.loadRegional(content_allocator, backing, file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev, package.value.rooms)
            else
                route_graph.load(content_allocator, backing, file.bytes, &stamp, &disc.?, &s2_events_hash.?, scene_source.?.bytes, ev, package.value.rooms)) catch |err| return diagnostic.record(file.path, err);
            const out = try content_allocator.create(route_graph.Packet);
            out.* = graph.value;
            break :blk out;
        } else null;
        if (!options.allow_modified) {
            if (s2_events) |ev| {
                if (s2_origin.retail and routes != null) {
                    ev.validateFaceSources(routes.?.areas) catch |err| return diagnostic.record("s2_events.zon", err);
                } else for (ev.areas) |a| if (a.party_faces != null)
                    return diagnostic.record("s2_events.zon", error.S2PartyFaceSourceMismatch);
            }
        }
        // The authentic executable/BOOT growth tables and emitter's bounded
        // PCs form one authority. A half-upgraded package cannot enable A73.
        const floors_claim = if (s2_events) |ev| ev.level_floors != null else false;
        const growth_claim = if (initial_party) |p| p.level_growth != null else false;
        if (floors_claim != growth_claim or (growth_claim and !s2_origin.retail))
            return diagnostic.record("s2_events.zon", error.S2LevelGrowthSourceMismatch);
        if (s2_events) |ev| {
            const claimed = if (initial_party) |p| p.random_origin != null else false;
            for (ev.rooms) |room| {
                // Compact and regular world overlay rows are separate ABIs.
                if ((claimed and s2_origin.retail and room.region < 11) != (room.random_source != null) or
                    (room.random_source != null and routes == null)) return diagnostic.record("s2_events.zon", error.S2RandomRoomMismatch);
            }
        }
        const program_package: ?*const s2_staging.Package = blk: {
            const ev = s2_events orelse break :blk null;
            const reg = if (ev.program_calls) |*r| r else break :blk null;
            // An optional worker claim adds behavior authority: only a
            // qualified US retail start and its validated original roster
            // and initial party can lend that authority. Packet.load already
            // checks the worker against the verified registry and setup stamp.
            if (reg.party_in != null and (!s2_origin.retail or disc == null or native_roster == null or initial_party == null))
                return diagnostic.record("s2_events.zon", error.S2PartyWorkerRequiresNativeStart);
            if (reg.setup_sha256 == null) break :blk null;
            const graph = routes orelse return diagnostic.record("s2_events.zon", error.MissingS2StagePaths);
            if (graph.stage_paths == null) return diagnostic.record("s2_route_graph.zon", error.MissingS2StagePaths);
            const material = s2_event_runtime.program.calls.material;
            const bytes = directory.readFileAlloc(io, material.path, backing, .limited(material.byte_len + 1)) catch |e| return diagnostic.record(material.path, e);
            defer backing.free(bytes);
            const volume = material.Volume.open(bytes, reg) catch |e| return diagnostic.record(material.path, e);
            const pkg = try content_allocator.create(s2_staging.Package);
            pkg.* = .{ .graph = graph, .events = ev, .volume = volume };
            break :blk pkg;
        };
        const save_hashes = try content_allocator.create(journey.SaveContentHashes);
        save_hashes.* = .{ .spells = .{ .packet = spell_scenes }, .unites = .{ .packet = unite_actors } };
        return .{ .arena = arena, .save_content_hashes = save_hashes, .package = package.value, .combat = combat.value, .data = data.value, .items = items.value, .shared_item_catalogue = shared_items, .s2_item_catalogue = native_items, .s2_merchants = native_merchants, .s2_roster = native_roster, .s2_initial_party = initial_party, .s2_route_graph = routes, .inn = inn_rules, .ui = ui, .field_locale = field_locale, .battle_host = try battle.IntegrationHost.init(content_allocator), .spell_scenes = spell_scenes, .unite_actors = unite_actors, .room_battles = room_battles, .s1_story_events = s1_story_events, .s2_events = s2_events, .s2_effect_asset = effect_asset, .s2_program_package = program_package, .s2_retail_start_origin = s2_origin.retail, .s2_war_plans = s2_war_plans, .s2_duel_programs = s2_duel_programs, .dice_host = dice_host, .dice_model = dice_model, .duel_art = duel_art, .crossing_art = crossing.crossing_art, .boat_data = crossing.boat_data, .teleport_catalogue = teleport_catalogue, .region_bgm = region_bgm };
    }

    /// Source diagnostics only. This does not create a live loader or tell
    /// Journey that a field predicate, optical read, or transition occurred.
    pub fn observeStageVisit(self: *const Bundle, origin: route_graph.Address, logical: u8, visit: u64, sample: s2_staging.Sample) !s2_staging.Session {
        return s2_staging.Session.open(self.s2_route_graph orelse return error.MissingS2StagePaths, &self.package, origin, logical, visit, sample);
    }

    /// A read-only observer of original resources for an already-bound field
    /// VM. It does not issue a live read, invoke code, or complete an A46.
    pub fn observeProgramVisit(self: *const Bundle, vm: *const s2_event_runtime.State, origin: s2_staging.Address, logical: u8, sample: s2_staging.Sample) !s2_staging.Session {
        if (self.s2_events != vm.packet) return error.WrongS2ProgramVisit;
        return s2_staging.Session.openWithPrograms(self.s2_route_graph orelse return error.MissingS2StagePaths, &self.package, origin, logical, vm.room_visit, sample, vm);
    }

    pub fn allocator(self: *const Bundle) std.mem.Allocator {
        return self.arena.allocator();
    }

    pub fn missingStrikeKnockout(self: *const Bundle, enemy_id: []const u8) bool {
        const counter = (self.unite_actors orelse return false).counter orelse return false;
        if (counter.party_melee == null and counter.ranged == null) return false;
        for (self.combat.encounters) |encounter| {
            for (encounter.enemies) |id| {
                if (!std.mem.eql(u8, id, enemy_id)) continue;
                const scenes = self.spell_scenes orelse return true;
                const reaction = scenes.reactionPose(enemy_id) orelse return true;
                return reaction.knockout == null;
            }
        }
        return false;
    }

    pub fn deinit(self: *Bundle) void {
        const arena = self.arena;
        const backing = arena.child_allocator;
        arena.deinit();
        backing.destroy(arena);
        self.* = undefined;
    }
};

const S2StartOrigin = struct {
    schema: []const u8 = "",
    release: []const u8 = "",
    start_origin: ?enum { retail_new_game, selected_area_preview } = null,
    new_game_zon_sha256: []const u8 = "",
    journey_zon_sha256: []const u8 = "",
};

pub fn matchesRetailTitleOrigin(allocator: std.mem.Allocator, provenance: []const u8, journey_bytes: []const u8, seed_sha: ?[]const u8) !bool {
    const expected_seed = seed_sha orelse return false;
    if (expected_seed.len != 64) return false;
    const row = zon_load.parseFromSlice(S2StartOrigin, allocator, provenance, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    defer row.deinit();
    const value = row.value;
    if (!std.mem.eql(u8, value.schema, "suikoden2-campaign-package/1") or
        !std.mem.eql(u8, value.release, "north_america_1_0") or
        value.start_origin != .retail_new_game or
        !std.mem.eql(u8, value.new_game_zon_sha256, expected_seed)) return false;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(journey_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, value.journey_zon_sha256, &hex);
}

const S2OriginEvidence = struct { retail: bool = false, regional_items: bool = false, war_stamp: ?journey.war.s2.Hash = null, duel_stamp: ?[]const u8 = null, item_stamp: ?[]const u8 = null, merchant_stamp: ?[64]u8 = null, roster_stamp: ?[64]u8 = null, route_stamp: ?[64]u8 = null, initial_party_stamp: ?[64]u8 = null };

fn matchesAnyRegionalS2Origin(allocator: std.mem.Allocator, provenance: []const u8, journey_bytes: []const u8, seed_sha: ?[]const u8) !bool {
    const expected_seed = seed_sha orelse return false;
    if (expected_seed.len != 64) return false;
    const row = zon_load.parseFromSlice(S2StartOrigin, allocator, provenance, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    defer row.deinit();
    const value = row.value;
    if (!std.mem.eql(u8, value.schema, "suikoden2-campaign-package/1") or
        std.mem.eql(u8, value.release, "north_america_1_0") or
        value.release.len == 0 or
        value.start_origin != .retail_new_game or
        !std.mem.eql(u8, value.new_game_zon_sha256, expected_seed)) return false;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(journey_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, value.journey_zon_sha256, &hex);
}

fn readS2Origin(
    allocator: std.mem.Allocator,
    content_allocator: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    journey_bytes: []const u8,
    seed_sha: ?[]const u8,
    diagnostic: *Diagnostic,
    allow_modified: bool,
) !S2OriginEvidence {
    const path = "s2_provenance.zon";
    const bytes = readRaw(allocator, io, directory, path, 32 * 1024) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return .{},
    };
    defer allocator.free(bytes);
    const Claim = struct { war_deployment_sha256: ?[]const u8 = null, duel_programs_sha256: ?[]const u8 = null, item_catalogue_sha256: ?[]const u8 = null, merchant_calls_sha256: ?[]const u8 = null, roster_sources_sha256: ?[]const u8 = null, route_graph_sha256: ?[]const u8 = null, initial_party_sha256: ?[]const u8 = null };
    const origin_matches_modified = if (allow_modified) blk: {
        const row = zon_load.parseFromSlice(S2StartOrigin, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => break :blk false,
        };
        defer row.deinit();
        break :blk std.mem.eql(u8, row.value.schema, "suikoden2-campaign-package/1") and row.value.start_origin == .retail_new_game;
    } else false;
    if (origin_matches_modified or !try matchesRetailTitleOrigin(allocator, bytes, journey_bytes, seed_sha)) {
        if (origin_matches_modified or try matchesAnyRegionalS2Origin(allocator, bytes, journey_bytes, seed_sha)) {
            const claim = zon_load.parseWire(Claim, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(path, err);
            defer claim.deinit();
            var reg_out = S2OriginEvidence{ .retail = origin_matches_modified, .regional_items = true };
            if (claim.value.item_catalogue_sha256) |stamp| {
                if (stamp.len == 64) reg_out.item_stamp = try content_allocator.dupe(u8, stamp);
            }
            if (claim.value.war_deployment_sha256) |stamp| {
                if (stamp.len == 64) {
                    var h: journey.war.s2.Hash = undefined;
                    @memcpy(&h, stamp[0..64]);
                    reg_out.war_stamp = h;
                }
            }
            if (claim.value.duel_programs_sha256) |stamp| {
                if (stamp.len == 64) reg_out.duel_stamp = try content_allocator.dupe(u8, stamp);
            }
            if (claim.value.route_graph_sha256) |stamp| {
                if (stamp.len == 64) reg_out.route_stamp = route_graph.claim(stamp) catch null;
            }
            if (claim.value.merchant_calls_sha256) |stamp| {
                if (reg_out.item_stamp != null and stamp.len == 64) {
                    var raw: [32]u8 = undefined;
                    if (std.fmt.hexToBytes(&raw, stamp)) |_| {
                        reg_out.merchant_stamp = std.fmt.bytesToHex(raw, .lower);
                    } else |_| {}
                }
            }
            if (claim.value.roster_sources_sha256) |stamp| {
                if (stamp.len == 64) reg_out.roster_stamp = roster_sources.claim(stamp) catch null;
            }
            if (claim.value.initial_party_sha256) |stamp| {
                if (reg_out.item_stamp != null and reg_out.roster_stamp != null and stamp.len == 64) {
                    reg_out.initial_party_stamp = roster_sources.claim(stamp) catch null;
                }
            }
            return reg_out;
        }
        return .{};
    }
    // Only a matching retail package can opt in. A well-formed legacy
    // receipt has no field, not a claim that its placeholder is a scenario.
    const claim = zon_load.parseWire(Claim, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(path, err);
    defer claim.deinit();
    var out = S2OriginEvidence{ .retail = true };
    if (claim.value.war_deployment_sha256) |stamp| {
        const original = journey.war.s2.north_america_v1_deployment;
        if (!std.mem.eql(u8, stamp, &original)) return diagnostic.record(path, error.S2WarProvenanceMismatch);
        out.war_stamp = original;
    }
    if (claim.value.duel_programs_sha256) |stamp| {
        if (!std.mem.eql(u8, stamp, journey.duel.s2.retail_content)) return diagnostic.record(path, error.S2DuelProvenanceMismatch);
        out.duel_stamp = journey.duel.s2.retail_content;
    }
    if (claim.value.item_catalogue_sha256) |stamp| {
        if (!std.mem.eql(u8, stamp, s2_catalogue.retail_stamp)) return diagnostic.record(path, error.S2ItemProvenanceMismatch);
        out.item_stamp = s2_catalogue.retail_stamp;
    }
    if (claim.value.initial_party_sha256) |stamp| {
        if (claim.value.item_catalogue_sha256 == null or claim.value.roster_sources_sha256 == null) return diagnostic.record(path, error.S2InitialPartyMissingCatalogues);
        out.initial_party_stamp = roster_sources.claim(stamp) catch |err| return diagnostic.record(path, err);
    }
    if (claim.value.route_graph_sha256) |stamp| out.route_stamp = route_graph.claim(stamp) catch |err| return diagnostic.record(path, err);
    if (claim.value.roster_sources_sha256) |stamp| out.roster_stamp = roster_sources.claim(stamp) catch |err| return diagnostic.record(path, err);
    if (claim.value.merchant_calls_sha256) |stamp| {
        if (out.item_stamp == null) return diagnostic.record(path, error.S2MerchantsRequireNativeItems);
        if (stamp.len != 64) return diagnostic.record(path, error.InvalidS2MerchantHash);
        var raw: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&raw, stamp) catch return diagnostic.record(path, error.InvalidS2MerchantHash);
        const canonical = std.fmt.bytesToHex(raw, .lower);
        if (!std.mem.eql(u8, stamp, &canonical)) return diagnostic.record(path, error.InvalidS2MerchantHash);
        out.merchant_stamp = canonical;
    }
    return out;
}

fn readS2ProgramDisc(
    backing: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    mismatch: anyerror,
    allow_regional: bool,
) ![64]u8 {
    // An explicit release binding must still match the independent physical
    // disc claim, not merely a list of special-mode IDs in journey.zon.
    const disc = try readArtifact(backing, io, directory, "disc-source", 4096, diagnostic, format);
    defer backing.free(disc.bytes);
    const Source = struct { schema: []const u8, release: []const u8, boot_path: []const u8, boot_sha256: []const u8 };
    const source = zon_load.parseWire(Source, backing, disc.bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(disc.path, err);
    defer source.deinit();
    if (!std.mem.eql(u8, source.value.schema, "suikoden2-disc-source/1") or source.value.boot_sha256.len != 64)
        return diagnostic.record(disc.path, mismatch);
    if (!allow_regional and (!std.mem.eql(u8, source.value.release, "north_america_1_0") or !std.mem.eql(u8, source.value.boot_path, "SLUS_009.58")))
        return diagnostic.record(disc.path, mismatch);
    if (allow_regional and (source.value.release.len == 0 or source.value.boot_path.len == 0))
        return diagnostic.record(disc.path, mismatch);
    var binary_hash: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&binary_hash, source.value.boot_sha256) catch return diagnostic.record(disc.path, mismatch);
    const hash = std.fmt.bytesToHex(binary_hash, .lower);
    if (!std.mem.eql(u8, source.value.boot_sha256, &hash)) return diagnostic.record(disc.path, mismatch);
    return hash;
}

fn loadS2WarPlans(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: journey.war.s2.Hash,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const journey.war.s2.Packet {
    const resource = try readArtifact(backing, io, directory, "war/scenarios", 256 * 1024, diagnostic, format);
    defer backing.free(resource.bytes);
    // arena owns every nested allocation of the retained packet.
    const parsed = (if (allow_modified) journey.war.loadScenariosModified(arena, resource.bytes) else if (regional) journey.war.loadScenariosRegional(arena, resource.bytes, stamp) else journey.war.loadScenarios(arena, resource.bytes, stamp)) catch |err| return diagnostic.record(resource.path, err);
    const verified = switch (parsed) {
        .s2 => |p| p.value,
        .s1 => return diagnostic.record(resource.path, error.UnexpectedWarScenarioSchema),
    };
    if (!allow_modified and !std.mem.eql(u8, &executable, &verified.executable_sha256))
        return diagnostic.record("disc-source.zon", error.S2WarDiscSourceMismatch);
    const retain = try arena.create(journey.war.s2.Packet);
    retain.* = verified;
    return retain;
}

fn loadS2DuelPrograms(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: []const u8,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const journey.duel.s2.Packet {
    const resource = try readArtifact(backing, io, directory, "duel/duels", journey.duel.s2.max_bytes, diagnostic, format);
    defer backing.free(resource.bytes);
    const p = journey.duel.loadPrograms(arena, resource.bytes, .{ .s2 = .{
        .origin = .retail_new_game,
        .executable_sha256 = &executable,
        .expected_sha256 = stamp,
        .regional = regional,
        .allow_modified = allow_modified,
    } }) catch |err| {
        if (err == error.S2DuelDiscSourceMismatch) return diagnostic.record("disc-source.zon", err);
        return diagnostic.record(resource.path, err);
    };
    const retain = try arena.create(journey.duel.s2.Packet);
    retain.* = switch (p) {
        .s2 => |data| data.value,
        .s1 => return diagnostic.record(resource.path, error.WrongDuelPackageKind),
    };
    return retain;
}

fn loadS2ItemCatalogue(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: []const u8,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const s2_catalogue.Packet {
    const file = try readArtifact(backing, io, directory, "services/s2_item_catalogue", s2_catalogue.max_bytes, diagnostic, format);
    defer backing.free(file.bytes);
    const p = (if (allow_modified) s2_catalogue.loadModified(arena, file.bytes) else if (regional) s2_catalogue.loadRegional(arena, file.bytes, &executable, stamp) else s2_catalogue.load(arena, file.bytes, &executable, stamp)) catch |err| {
        if (err == error.S2ItemDiscSourceMismatch) return diagnostic.record("disc-source.zon", err);
        return diagnostic.record(file.path, err);
    };
    const out = try arena.create(s2_catalogue.Packet);
    out.* = p.value;
    return out;
}

fn readRaw(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, path: []const u8, limit: usize) ![]u8 {
    // Zig's stream limit is exclusive; callers supply the maximum accepted file size.
    const bytes = try directory.readFileAlloc(io, path, allocator, .limited(limit + 1));
    if (bytes.len > limit) {
        allocator.free(bytes);
        return error.StreamTooLong;
    }
    return bytes;
}

fn read(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, path: []const u8, limit: usize, diagnostic: *Diagnostic) ![]u8 {
    return readRaw(allocator, io, directory, path, limit) catch |err| return diagnostic.record(path, err);
}

const Artifact = struct { path: []const u8, bytes: []u8 };

const ArtifactFormat = enum {
    native_only,

    fn missingPath(comptime _: ArtifactFormat, comptime stem: []const u8) []const u8 {
        return stem ++ ".zon";
    }
};

/// Reads a compiler-owned `.zon` artifact by stem.
fn readOptionalArtifact(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, comptime stem: []const u8, limit: usize, diagnostic: *Diagnostic, comptime format: ArtifactFormat) !?Artifact {
    return readArtifact(allocator, io, directory, stem, limit, diagnostic, format) catch |err| switch (err) {
        error.FileNotFound => {
            diagnostic.* = .{};
            return null;
        },
        else => return err,
    };
}

fn readArtifact(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, comptime stem: []const u8, limit: usize, diagnostic: *Diagnostic, comptime format: ArtifactFormat) !Artifact {
    _ = format;
    const zon_path = stem ++ ".zon";
    const bytes = try read(allocator, io, directory, zon_path, limit, diagnostic);
    errdefer allocator.free(bytes);
    if ((zon_load.wireFormat(bytes) catch return diagnostic.record(zon_path, error.ParseZon)) != .zon)
        return diagnostic.record(zon_path, error.ParseZon);
    return .{ .path = zon_path, .bytes = bytes };
}
