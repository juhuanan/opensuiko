//! Headless boot: resolve content, load the bundle, build the initial state and
//! locate the save directory. The launcher owns window, input and rendering.
const std = @import("std");
const clear_data = @import("clear_data");
const field = @import("field");
const battle = @import("battle");
const engine = @import("journey");
const journey = @import("journey");
const journey_content = @import("journey_content");
const new_game = @import("new_game");
const party_content = @import("party_content");
const package_host = @import("package_host");
const saves = @import("save_file");
const audio_route = @import("audio_route");
const field_audio = @import("field_audio");
pub const LevelDraws = battle.systems.Draws;
pub const ParsedSeed = new_game.Parsed;
pub const s2_logo_width = journey_content.s2_logo_width;
pub const s2_logo_height = journey_content.s2_logo_height;

const title_ui = journey_content.title;
// Borrow Boot's existing opening state; ordinary menu ticks do not copy a Journey.
pub const TitleStep = struct { effect: title_ui.Effect, opening: ?*const engine.State = null };

pub const Boot = struct {
    allocator: std.mem.Allocator,
    path: []u8,
    save_path: ?[]u8,
    bundle: journey_content.Bundle,
    party: ?party_content.Content,
    seed: ?new_game.Parsed = null,
    hero_name_override: ?[]u8 = null,
    s2_opening_media: bool = false,
    s2_startup_logo: bool = false,
    has_gallery_dir: bool = false,
    s1_clear_data: ?clear_data.ParsedClearData = null,
    members: []battle.Member,
    state: engine.State,

    pub fn loadS1ClearData(self: *Boot, io: std.Io, dir: std.Io.Dir) bool {
        var loaded = clear_data.read(io, self.allocator, dir) catch return false;
        if (!clear_data.isSuikoden1ClearData(loaded.value)) {
            loaded.deinit();
            return false;
        }
        if (self.s1_clear_data) |*prior| prior.deinit();
        self.s1_clear_data = loaded;
        return true;
    }

    pub fn applyS1ClearData(state: *engine.State, record: clear_data.Record) void {
        const carry = clear_data.buildS2Carryover(record);
        if (state.s2.vm) |*vm| {
            vm.applyS1Carryover(carry.hero_name, carry.castle_name, carry.full_108_stars);
        }
        for (0..state.combat.partyCount()) |i| {
            const pid = state.combat.progress.party.at(i).id;
            if (carry.bonusForProfileId(pid)) |b| {
                const ch = state.combat.characterMut(i);
                ch.level = @min(@as(u8, 99), ch.level +| b.level_bonus);
                ch.weapon_level = @min(@as(u8, 16), ch.weapon_level +| b.weapon_level_bonus);
            }
        }
        for (state.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            const pid = state.combat.progress.party.backing()[slot].id;
            if (carry.bonusForProfileId(pid)) |b| {
                const ch = &state.combat.characters[slot];
                ch.level = @min(@as(u8, 99), ch.level +| b.level_bonus);
                ch.weapon_level = @min(@as(u8, 16), ch.weapon_level +| b.weapon_level_bonus);
            }
        }
    }

    pub fn s2StartupLogoRgba(self: *const Boot, io: std.Io) !?[]u8 {
        if (!self.s2_startup_logo) return null;
        var directory = try std.Io.Dir.cwd().openDir(io, self.path, .{});
        defer directory.close(io);
        return try journey_content.loadS2StartupLogoRgba(self.allocator, io, directory);
    }

    pub fn newState(self: *Boot) !engine.State {
        return self.newStateNamed(null);
    }

    pub fn newStateNamed(self: *Boot, hero_name: ?[]const u8) !engine.State {
        var out: engine.State = undefined;
        try self.newStateNamedInto(&out, hero_name);
        return out;
    }

    pub fn newStateNamedInto(self: *Boot, out: *engine.State, hero_name: ?[]const u8) !void {
        const seed = (self.seed orelse return error.MissingNewGameSeed).value;
        var hero = seed.hero;
        const name = if (hero_name) |custom| if (custom.len != 0) try self.allocator.dupe(u8, custom) else null else null;
        errdefer if (name) |owned| self.allocator.free(owned);
        if (name) |owned| hero.member.name = owned;
        try hero.validate();
        try self.initializeInPlace(out, .{ .opening = .{ .hero = hero, .money = seed.money } }, self.bundle.s2_retail_start_origin, name);
        switch (seed.story_defaults) {
            .field_programs => if (out.field_state.progress.story.scenario == null) return error.MissingNewGameStoryDefaults,
            .none => if (!self.bundle.data.isSuikoden2() and !seed.isPcProfile()) return error.MissingNewGameStoryDefaults,
        }
        if (self.hero_name_override) |old| self.allocator.free(old);
        self.hero_name_override = name;
    }

    pub fn titleNameProfile(self: *const Boot) ?*const title_ui.native_names.Profile {
        if (!self.bundle.s2_retail_start_origin) return null;
        const initial = self.bundle.s2_initial_party orelse return null;
        return if (initial.title_name_input) |*keys| keys else null;
    }

    pub fn prepareTitle(self: *const Boot) title_ui.State {
        var state = title_ui.State.bootWithMovies();
        state.opening_context = true;
        state.awaiting_start = true;
        state.setNamingDefault(self.namingDefault());
        state.s2_name_keys = self.titleNameProfile();
        if (self.has_gallery_dir) {
            state.applyClearData(clear_data.GalleryUnlocks.allUnlocked(), .full_108_stars);
        }
        if (self.s2_opening_media) {
            state.s2_opening_media = true;
            state.movie_stage = if (self.s2_startup_logo) .logo else .opening;
            state.phase = .movie;
            state.attract_idle_limit = 0;
        } else if (state.s2_name_keys != null) {
            // MovieSpec/attract are S1 assets. Present the port title shell
            // until the S2 streams/BOOT scheduler have an actual owner.
            state.phase = .title;
            state.attract_idle_limit = 0;
        }
        return state;
    }

    /// The same input owner runs in the launcher and without a window.
    /// A portable named opening is not a returned PS1 title clock sample.
    pub fn tickTitle(self: *Boot, state: *title_ui.State, input: title_ui.Input) !TitleStep {
        if (state.s2_name_keys != self.titleNameProfile()) return error.UnboundS2TitleProfile;
        const before = state.*;
        const effect = state.tick(input);
        if (effect != .start_opening) return .{ .effect = effect };
        errdefer state.* = before;
        if (state.s2_name_keys != null) {
            const draft = state.s2_named orelse return error.UnboundS2TitleName;
            const allow_yes = state.s1_clear_data_available and state.s1_import_requested;
            if (!std.meta.eql(draft, state.s2_name.draft) or draft.len == 0 or state.s2_prompt != .import_save or (state.yes and !allow_yes))
                return error.UnboundS2TitleName;
            const text = try draft.toText();
            if (!std.mem.eql(u8, state.heroName(), text.slice())) return error.UnboundS2TitleName;
        }
        try self.newStateNamedInto(&self.state, state.heroName());
        if (state.s1_import_requested) {
            if (self.s1_clear_data) |*cd| {
                applyS1ClearData(&self.state, cd.value);
            }
        }
        return .{ .effect = effect, .opening = &self.state };
    }

    pub fn namingDefault(self: *const Boot) []const u8 {
        return self.seed.?.value.default_name;
    }

    pub fn newFixtureState(self: *Boot, start: engine.State.Start) !engine.State {
        if (!@import("builtin").is_test) @compileError("fixture starts are test-only");
        var out: engine.State = undefined;
        try self.initializeInPlace(&out, start, false, null);
        return out;
    }

    pub fn initFixtureState(self: *Boot, out: *engine.State, start: engine.State.Start) !void {
        if (!@import("builtin").is_test) @compileError("fixture starts are test-only");
        try self.initializeInPlace(out, start, false, null);
    }

    fn initializeInPlace(self: *Boot, state: *engine.State, start: engine.State.Start, retail_s2: bool, choice: ?[]const u8) !void {
        try state.initInPlace(self.bundle.package, self.bundle.data, self.bundle.combat, self.bundle.items, self.bundle.inn, self.members, start);
        state.save_content_hashes = self.bundle.save_content_hashes;
        if (self.bundle.battle_host) |host| state.combat.integration = .{ .host = host };
        if (self.bundle.spell_scenes) |packet| try state.combat.attachSpellScenes(packet);
        if (self.bundle.unite_actors) |packet| try state.combat.attachUniteActors(packet);
        state.room_battles = self.bundle.room_battles;
        if (state.room_battles) |rooms| rooms.settled_actors = null;
        state.dice_host = self.bundle.dice_host;
        state.teleport_catalogue = self.bundle.teleport_catalogue;
        state.dice_model = self.bundle.dice_model;
        state.boat_data = self.bundle.boat_data;
        state.menu.region_bgm = self.bundle.region_bgm;
        if (state.dice_host) |host| {
            host.session = null;
            host.owner = .field;
        }
        state.shared_item_catalogue = self.bundle.shared_item_catalogue;
        if (state.packagedOpeningRoute() != null) state.route = .{};
        state.seedFieldStoryDefaults();
        state.updateOpeningPartyMilestone();
        state.enterEncounterRoom();
        if (self.party) |*value| {
            state.party_catalog = value.catalog.value;
            state.party_bindings = value.bindings.value;
            state.world_battle_enabled = true;
        }
        try state.validateScenePartyChanges();
        try state.initializeRoomVisit();
        if (self.bundle.s1_story_events) |packet| {
            state.s1_vm = journey.s1_story_runtime.State.init(packet);
            state.s1_vm.?.enterRoom(journey.roomId(state.package, state.field_state.room));
        }
        if (self.bundle.s2_events) |packet| {
            state.s2.duel_programs = self.bundle.s2_duel_programs;
            state.s2.war_plans = self.bundle.s2_war_plans;
            state.s2.merchants = self.bundle.s2_merchants;
            state.s2.item_catalogue = self.bundle.s2_item_catalogue;
            state.s2.vm = journey.s2_event_runtime.State.init(packet);
            if (self.hero_name_override) |hero_name| if (hero_name.len > 0) {
                state.s2.vm.?.setHeroName(hero_name);
            };
            state.s2.vm.?.effect_asset = if (retail_s2) self.bundle.s2_effect_asset else null;
            state.s2.vm.?.portable_stages = retail_s2 and self.bundle.s2_initial_party != null and self.bundle.s2_program_package != null;
            if (retail_s2) if (self.bundle.s2_initial_party) |p| if (p.level_growth) |*rates| {
                state.s2.growth = try journey.field_growth.Session.init(p, rates);
                state.s2.random = try journey.random_custody.Custody.fieldWithoutTitle(if (p.random_origin) |*v| v else null);
                state.s2.vm.?.cold_unformed_varia = true;
            };
            if (retail_s2) if (self.bundle.s2_initial_party) |p| if (p.name_copy) |claim| {
                try state.s2.vm.?.bindColdNames(claim, self.bundle.s2_roster orelse return error.UnboundS2ActorNames, choice);
            };
            const slots = journey.s2_event_runtime.activePartySlots(&state.combat);
            if (retail_s2) state.s2.vm.?.character_status = try journey.s2_event_runtime.CharacterStatus.cold(slots);
            const party_claim = if (state.s2.vm.?.portable_stages) blk: {
                const reg = if (packet.program_calls) |*v| v else return error.UnboundS2ProgramRegistry;
                break :blk reg.party_in != null;
            } else false;
            if (party_claim) {
                const physical = self.bundle.s2_initial_party.?;
                const shared = slots orelse return error.UnboundS2Formation;
                if (!std.mem.eql(u8, shared[0..6], physical.physical_slots[0..6])) return error.UnboundS2Formation;
                // BOOT clears save[12F0..A000], skips the PARTY.BIN restore
                // and installs CID1 before field entry. Room-init fibers may
                // revoke this witness; never repopulate it after their work.
                state.s2.vm.?.party_origin_slots = physical.physical_slots;
            }
            state.s2.vm.?.enterRoomAt(journey.roomId(state.package, state.field_state.room), .{
                .entry_view = state.s2FollowView(),
                .actor_port = if (state.field_event == null) .{ .hero = &state.field_state, .package = state.package } else null,
                .hero_x = state.field_state.x,
                .hero_y = state.field_state.y,
                .hero_facing = state.field_state.facing,
                .scene_ticks = state.field_state.scene_ticks,
                .party_slots = slots,
            });
            if (state.s2.vm.?.portable_stages) {
                state.s2.program_stage = try journey.program_stage.Driver.cold(self.bundle.s2_program_package.?, &state.s2.vm.?);
                if (party_claim)
                    state.s2.program_stage.?.party_source = .{ .seed = self.bundle.s2_initial_party.?, .identities = self.bundle.s2_roster orelse return error.UnboundS2PartyInIdentity };
            }
        }
    }

    pub fn deinit(self: *Boot) void {
        if (self.s1_clear_data) |*cd| cd.deinit();
        if (self.hero_name_override) |name| self.allocator.free(name);
        if (self.party) |*value| value.deinit();
        if (self.seed) |seed| seed.deinit();
        self.bundle.deinit();
        self.allocator.free(self.members);
        self.allocator.free(self.path);
        if (self.save_path) |save| self.allocator.free(save);
    }
};

pub fn load(init: std.process.Init, args: []const [:0]const u8, check_journey_files: bool, diagnostic: *journey_content.Diagnostic) !Boot {
    var result: Boot = undefined;
    try loadInto(&result, init, args, check_journey_files, diagnostic);
    return result;
}

/// Heap-friendly in-place variant of `load` so callers can initialize a
/// heap-allocated `Boot` without placing it on the stack.
pub fn loadInto(out: *Boot, init: std.process.Init, args: []const [:0]const u8, check_journey_files: bool, diagnostic: *journey_content.Diagnostic) !void {
    const allocator = init.gpa;
    const first: usize = 1;
    if (args.len > first + 1) return error.InvalidArguments;
    const executable_directory = try std.process.executableDirPathAlloc(init.io, allocator);
    defer allocator.free(executable_directory);
    var content_diagnostic = package_host.Diagnostic.init(allocator);
    defer content_diagnostic.deinit();
    var content_location = package_host.resolveContent(
        allocator,
        init.io,
        executable_directory,
        if (args.len > first) args[first] else null,
        init.environ_map,
        &content_diagnostic,
    ) catch |err| {
        std.log.err("Content package ({s}): {s} -- {s}", .{ content_diagnostic.subject orelse "", content_diagnostic.message orelse @errorName(err), content_diagnostic.hint orelse "" });
        return err;
    };
    defer content_location.deinit();
    try loadDirectoryWithOptionsInto(out, init, content_location.path, check_journey_files, diagnostic, null);
}

/// Load a package directly from `dir_path` without comparing its
/// `disc-source.zon` against the executable's compile-time `-Dpackage-content`.
/// Used by multi-package tools such as `suikoden-manager` and cross-region tests.
pub fn loadDirectory(init: std.process.Init, dir_path: []const u8, check_journey_files: bool, diagnostic: *journey_content.Diagnostic) !Boot {
    return loadDirectoryWithOptions(init, dir_path, check_journey_files, diagnostic, null);
}

pub fn loadDirectoryWithOptions(
    init: std.process.Init,
    dir_path: []const u8,
    check_journey_files: bool,
    diagnostic: *journey_content.Diagnostic,
    allow_modified_override: ?bool,
) !Boot {
    var result: Boot = undefined;
    try loadDirectoryWithOptionsInto(&result, init, dir_path, check_journey_files, diagnostic, allow_modified_override);
    return result;
}

pub fn loadDirectoryWithOptionsInto(
    out: *Boot,
    init: std.process.Init,
    dir_path: []const u8,
    check_journey_files: bool,
    diagnostic: *journey_content.Diagnostic,
    allow_modified_override: ?bool,
) !void {
    const allocator = init.gpa;
    const executable_directory = try std.process.executableDirPathAlloc(init.io, allocator);
    defer allocator.free(executable_directory);
    var content_diagnostic = package_host.Diagnostic.init(allocator);
    defer content_diagnostic.deinit();
    const path = try allocator.dupe(u8, dir_path);
    errdefer allocator.free(path);
    const allow_modified = allow_modified_override orelse if (init.environ_map.get("OPENSUIKO_ALLOW_MODIFIED")) |v|
        (v.len > 0 and !std.mem.eql(u8, v, "0"))
    else
        false;
    if (!allow_modified) {
        _ = package_host.verifyPackage(allocator, init.io, path, check_journey_files, &content_diagnostic) catch |err| {
            std.log.err("Content package ({s}): {s} -- {s}", .{ content_diagnostic.subject orelse "", content_diagnostic.message orelse @errorName(err), content_diagnostic.hint orelse "" });
            return err;
        };
    } else {
        std.log.warn("OPENSUIKO_ALLOW_MODIFIED active: bypassing retail SHA-256 package pin (structural checks stay enabled).", .{});
    }
    var directory = try std.Io.Dir.cwd().openDir(init.io, path, .{});
    defer directory.close(init.io);
    const pc_profile = isPcSeed(allocator, init.io, directory);
    for ([_][]const u8{ "room.zon", "journey.zon", "battle/trial.zon" }) |artifact| {
        directory.access(init.io, artifact, .{}) catch |err| {
            diagnostic.* = .{ .path = artifact, .cause = err };
            return err;
        };
    }
    const load_opts: journey_content.LoadOptions = .{ .allow_modified = allow_modified };
    var bundle = try journey_content.Bundle.loadWithOptions(allocator, init.io, directory, diagnostic, load_opts);
    errdefer bundle.deinit();
    const is_s2 = bundle.data.isSuikoden2();
    var s2_opening_media = false;
    var s2_startup_logo = false;
    if (!is_s2) {
        if (!pc_profile) {
            directory.access(init.io, "battle/field_events.zon", .{}) catch |err| {
                diagnostic.* = .{ .path = "battle/field_events.zon", .cause = err };
                return err;
            };
        }
        if (check_journey_files) {
            try validateAudio(allocator, init.io, directory, diagnostic);
            if (!pc_profile) {
                try journey_content.checkMoviesWithOptions(allocator, init.io, directory, diagnostic, load_opts);
            } else if (directory.access(init.io, "video/movies.zon", .{})) |_| {
                try journey_content.checkMoviesWithOptions(allocator, init.io, directory, diagnostic, load_opts);
            } else |err| switch (err) {
                error.FileNotFound => {},
                else => {
                    diagnostic.* = .{ .path = "video/movies.zon", .cause = err };
                    return err;
                },
            }
        }
    } else {
        if (directory.access(init.io, journey_content.s2_startup_logo_path, .{})) |_| {
            if (!bundle.s2_retail_start_origin) {
                diagnostic.* = .{ .path = journey_content.s2_startup_logo_path, .cause = error.PreviewCannotLoadRetailStartupLogo };
                return error.PreviewCannotLoadRetailStartupLogo;
            }
            try journey_content.checkS2StartupLogoWithOptions(allocator, init.io, directory, diagnostic, load_opts);
            s2_startup_logo = true;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => {
                diagnostic.* = .{ .path = journey_content.s2_startup_logo_path, .cause = err };
                return err;
            },
        }
        if (directory.access(init.io, journey_content.s2_opening_movie_path, .{})) |_| {
            if (!bundle.s2_retail_start_origin) {
                diagnostic.* = .{ .path = journey_content.s2_opening_movie_path, .cause = error.PreviewCannotLoadRetailOpeningMovie };
                return error.PreviewCannotLoadRetailOpeningMovie;
            }
            try journey_content.checkS2OpeningMovieWithOptions(allocator, init.io, directory, diagnostic, load_opts);
            s2_opening_media = true;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => {
                diagnostic.* = .{ .path = journey_content.s2_opening_movie_path, .cause = err };
                return err;
            },
        }
        if (check_journey_files) {
            if (directory.access(init.io, "video/movies.zon", .{})) |_| {
                try journey_content.checkMoviesWithOptions(allocator, init.io, directory, diagnostic, load_opts);
            } else |err| switch (err) {
                error.FileNotFound => {},
                else => {
                    diagnostic.* = .{ .path = "video/movies.zon", .cause = err };
                    return err;
                },
            }
            try validateOptionalS2Audio(allocator, init.io, directory, diagnostic, allow_modified);
        }
    }
    const seed = loadSeedForJourneyWithOptions(allocator, init.io, directory, bundle.package, bundle.data, allow_modified) catch |err| {
        diagnostic.* = .{ .path = new_game.Config.path, .cause = err };
        return err;
    };
    errdefer seed.deinit();
    const members = try allocator.alloc(battle.Member, journey.roster_capacity);
    errdefer allocator.free(members);
    var party_diagnostic: party_content.Diagnostic = .{};
    var party = party_content.load(allocator, init.io, directory, !is_s2 and !seed.value.isPcProfile(), &party_diagnostic) catch |err| {
        if (party_diagnostic.path.len != 0) diagnostic.* = .{ .path = party_diagnostic.path, .cause = err };
        return err;
    };
    errdefer if (party) |*value| value.deinit();
    var save_path: ?[]u8 = package_host.stateDirectory(allocator, init.io, path, executable_directory, init.environ_map, &content_diagnostic) catch |err| {
        std.log.err("User data ({s}): {s}", .{ content_diagnostic.subject orelse "SUIKODEN_USER_DATA", content_diagnostic.message orelse @errorName(err) });
        diagnostic.* = .{ .path = "SUIKODEN_USER_DATA", .cause = err };
        return err;
    };
    errdefer if (save_path) |save| allocator.free(save);
    if (save_path == null) save_path = defaultSaveDirectory(allocator, init.environ_map, is_s2) catch null;
    const has_gallery_dir = if (directory.openDir(init.io, "gallery", .{})) |gd| blk_gal: {
        var d = gd;
        d.close(init.io);
        break :blk_gal true;
    } else |_| false;
    out.* = .{ .allocator = allocator, .path = path, .save_path = save_path, .bundle = bundle, .party = party, .seed = seed, .s2_opening_media = s2_opening_media, .s2_startup_logo = s2_startup_logo, .has_gallery_dir = has_gallery_dir, .members = members, .state = undefined };
    try out.newStateNamedInto(&out.state, null);
}

/// An explicit SUIKODEN_USER_DATA is the exact root on either game. Only the
/// implicit native fallback needs namespacing: both games have slot-1.zon.
pub fn defaultSaveDirectory(allocator: std.mem.Allocator, environment: *const std.process.Environ.Map, is_s2: bool) ![]u8 {
    const base = try saves.defaultDirectory(allocator, environment);
    if (!is_s2) return base;
    defer allocator.free(base);
    return std.fs.path.join(allocator, &.{ base, "Suikoden II" });
}

fn isPcSeed(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir) bool {
    const bytes = directory.readFileAlloc(io, new_game.Config.path, allocator, .limited(new_game.Config.max_bytes)) catch return false;
    defer allocator.free(bytes);
    return std.mem.indexOf(u8, bytes, "\"suikoden-new-game/pc-1\"") != null or
        std.mem.indexOf(u8, bytes, "\"suikoden-new-game/psp-1\"") != null;
}

pub fn loadSeed(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, package: field.Package) !new_game.Parsed {
    const bytes = try directory.readFileAlloc(io, new_game.Config.path, allocator, .limited(new_game.Config.max_bytes));
    defer allocator.free(bytes);
    const parsed = try new_game.load(allocator, bytes, package);
    errdefer parsed.deinit();
    if (!parsed.value.isPcProfile()) {
        try new_game.verifyCanonical(bytes);
    }
    return parsed;
}

pub fn loadSeedForJourney(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, package: field.Package, data: journey.Data) !new_game.Parsed {
    return loadSeedForJourneyWithOptions(allocator, io, directory, package, data, false);
}

pub fn loadSeedForJourneyWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, package: field.Package, data: journey.Data, allow_modified: bool) !new_game.Parsed {
    const bytes = try directory.readFileAlloc(io, new_game.Config.path, allocator, .limited(new_game.Config.max_bytes));
    defer allocator.free(bytes);
    if (data.isSuikoden2()) {
        if (!allow_modified) {
            try new_game.verifyCanonicalFor(bytes, data.new_game_sha256 orelse return error.CanonicalSeedMismatch);
        }
        return new_game.load(allocator, bytes, package);
    } else {
        const parsed = try new_game.load(allocator, bytes, package);
        errdefer parsed.deinit();
        if (!allow_modified and !parsed.value.isPcProfile()) {
            try new_game.verifyCanonical(bytes);
        }
        return parsed;
    }
}

fn validateOptionalS2Audio(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *journey_content.Diagnostic, allow_modified: bool) !void {
    if (audio_route.readNativeManifest(directory, io, allocator, audio_route.battle_manifest_path, 4096)) |raw| {
        defer allocator.free(raw);
        const parsed = audio_route.loadBattle(allocator, raw) catch |err| {
            diagnostic.* = .{ .path = audio_route.battle_manifest_path, .cause = err };
            return err;
        };
        defer parsed.deinit();
        for (parsed.value.tracks) |track| {
            const rel = try std.fs.path.join(allocator, &.{ "audio", track.path });
            defer allocator.free(rel);
            if (allow_modified) {
                directory.access(io, rel, .{}) catch |err| {
                    diagnostic.* = .{ .path = rel, .cause = err };
                    return err;
                };
            } else {
                const wave_bytes = directory.readFileAlloc(io, rel, allocator, .limited(@as(usize, track.frames) * 4 + 1024)) catch |err| {
                    diagnostic.* = .{ .path = rel, .cause = err };
                    return err;
                };
                defer allocator.free(wave_bytes);
                if (!track.matches(wave_bytes)) {
                    diagnostic.* = .{ .path = rel, .cause = error.BattleAudioResourceMismatch };
                    return error.BattleAudioResourceMismatch;
                }
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => {
            diagnostic.* = .{ .path = audio_route.battle_manifest_path, .cause = err };
            return err;
        },
    }

    if (audio_route.readNativeManifest(directory, io, allocator, audio_route.defeat_manifest_path, 4096)) |raw| {
        defer allocator.free(raw);
        const parsed = audio_route.loadDefeat(allocator, raw) catch |err| {
            diagnostic.* = .{ .path = audio_route.defeat_manifest_path, .cause = err };
            return err;
        };
        defer parsed.deinit();
        const track = parsed.value.track();
        const rel = try std.fs.path.join(allocator, &.{ "audio", track.path });
        defer allocator.free(rel);
        if (allow_modified) {
            directory.access(io, rel, .{}) catch |err| {
                diagnostic.* = .{ .path = rel, .cause = err };
                return err;
            };
        } else {
            const wave_bytes = directory.readFileAlloc(io, rel, allocator, .limited(@as(usize, track.frames) * 4 + 1024)) catch |err| {
                diagnostic.* = .{ .path = rel, .cause = err };
                return err;
            };
            defer allocator.free(wave_bytes);
            if (!track.matches(wave_bytes)) {
                diagnostic.* = .{ .path = rel, .cause = error.BattleAudioResourceMismatch };
                return error.BattleAudioResourceMismatch;
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => {
            diagnostic.* = .{ .path = audio_route.defeat_manifest_path, .cause = err };
            return err;
        },
    }

    if (audio_route.readNativeManifest(directory, io, allocator, audio_route.SoundContent.manifest_path, audio_route.SoundContent.max_bytes)) |raw| {
        defer allocator.free(raw);
        const parsed = audio_route.loadSounds(allocator, raw) catch |err| {
            diagnostic.* = .{ .path = audio_route.SoundContent.manifest_path, .cause = err };
            return err;
        };
        defer parsed.deinit();
        for (parsed.value.cues) |cue| {
            const rel = try std.fs.path.join(allocator, &.{ "audio/sfx", cue.path });
            defer allocator.free(rel);
            if (allow_modified) {
                directory.access(io, rel, .{}) catch |err| {
                    diagnostic.* = .{ .path = rel, .cause = err };
                    return err;
                };
            } else {
                const wave_bytes = directory.readFileAlloc(io, rel, allocator, .limited(@as(usize, cue.frames) * 4 + 1024)) catch |err| {
                    diagnostic.* = .{ .path = rel, .cause = err };
                    return err;
                };
                defer allocator.free(wave_bytes);
                if (!cue.matches(wave_bytes)) {
                    diagnostic.* = .{ .path = rel, .cause = error.BattleSoundResourceMismatch };
                    return error.BattleSoundResourceMismatch;
                }
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => {
            diagnostic.* = .{ .path = audio_route.SoundContent.manifest_path, .cause = err };
            return err;
        },
    }
}

fn validateAudio(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *journey_content.Diagnostic) !void {
    inline for (.{
        .{ field_audio.Content.manifest_path, field_audio.load },
        .{ audio_route.battle_manifest_path, audio_route.loadBattle },
        .{ audio_route.defeat_manifest_path, audio_route.loadDefeat },
        .{ audio_route.DiceContent.manifest_path, audio_route.loadDice },
    }) |entry| {
        const path, const parse = entry;
        const bytes = audio_route.readNativeManifest(directory, io, allocator, path, 4096) catch |err| {
            diagnostic.* = .{ .path = path, .cause = err };
            return err;
        };
        defer allocator.free(bytes);
        const parsed = parse(allocator, bytes) catch |err| {
            diagnostic.* = .{ .path = path, .cause = err };
            return err;
        };
        parsed.deinit();
    }
}
