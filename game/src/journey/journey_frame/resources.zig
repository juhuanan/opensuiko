//! GPU textures, canvases, shaders, audio/media players, and cached war renderer ownership.
const std = @import("std");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const field = @import("field");
const views = @import("platform_views");
const audio = views.audio;
const boot = @import("journey_boot");
const field_view = views.field_view;
const battle_spell_view = views.battle_spell_view;
const ui = @import("ui");
const title_view = views.title_view;
const movie_player_mod = views.movie_player;
const journey = @import("journey");
const duel_presentation = @import("journey_content").duel_presentation;
const party_view = views.party_view;
const world_view = @import("world_view");
const war_content = @import("war_content");
const war_view = @import("war_view");
const war_view_platform = @import("war_view_platform");
const war_manifest_data = @import("war_manifest_data");
const post_shader_mod = @import("post_shader");
const settings_platform = @import("settings_platform");
const dialogue_presentation = journey.field_dialogue_view.presentation;

pub const WarRenderer = struct {
    canvas: rl.RenderTexture2D,
    content_root: []const u8,
    platform: ?war_view_platform.Platform = null,
    manifest: ?war_content.ParsedManifest = null,
    view_model: ?war_view.View = null,
    external_backdrop: war_view_platform.ExternalBackdrop = .{},
    cached_scenario: [64]u8 = @splat(0),
    cached_len: usize = 0,

    pub fn init(content_root: []const u8) !WarRenderer {
        return .{
            .canvas = try raylib_app.loadPointCanvas(war_view.width, war_view.height),
            .content_root = content_root,
        };
    }

    pub fn deinit(self: *WarRenderer) void {
        self.external_backdrop.deinit();
        if (self.platform) |*platform| platform.deinit();
        if (self.manifest) |manifest| manifest.deinit();
        rl.unloadRenderTexture(self.canvas);
        self.* = undefined;
    }

    fn loadExternalBackdrop(self: *WarRenderer, allocator: std.mem.Allocator, scenario_id: []const u8) void {
        self.external_backdrop.deinit();
        if (self.content_root.len == 0) return;
        const bf_rel = std.fmt.allocPrint(allocator, "war/scenarios/{s}_battlefield.png", .{scenario_id}) catch return;
        defer allocator.free(bf_rel);
        const bf = raylib_app.loadPointTexture(allocator, self.content_root, bf_rel) catch return;
        self.external_backdrop.battlefield = bf;
        const sky_rel = std.fmt.allocPrint(allocator, "war/scenarios/{s}_sky.png", .{scenario_id}) catch return;
        defer allocator.free(sky_rel);
        self.external_backdrop.sky = raylib_app.loadPointTexture(allocator, self.content_root, sky_rel) catch null;
    }

    pub fn prepare(self: *WarRenderer, allocator: std.mem.Allocator, engine: anytype, command_index: u8, context: *const ui.Context) !void {
        if (self.manifest == null) self.manifest = try war_content.load(allocator, war_manifest_data.zon);
        if (self.platform == null) self.platform = try war_view_platform.Platform.init();
        const scenario_id = engine.scenario.id;
        if (self.view_model == null or !std.mem.eql(u8, self.cached_scenario[0..self.cached_len], scenario_id)) {
            self.view_model = try war_view.View.init(self.manifest.?.value, scenario_id);
            self.loadExternalBackdrop(allocator, scenario_id);
            const copy_len = @min(scenario_id.len, self.cached_scenario.len);
            @memcpy(self.cached_scenario[0..copy_len], scenario_id[0..copy_len]);
            self.cached_len = copy_len;
        }
        rl.beginTextureMode(self.canvas);
        defer rl.endTextureMode();
        rl.clearBackground(.black);
        try self.platform.?.drawWithBackdrop(&self.view_model.?, engine, command_index, "Confirm to continue", context, self.external_backdrop);
    }
};

pub const Resources = struct {
    allocator: std.mem.Allocator,
    audio_player: audio.Player,
    movie_player: movie_player_mod.MoviePlayer,
    title_media: title_view.Media,
    s2_startup_logo: ?rl.Texture2D = null,
    atlas: rl.Texture2D,
    field_font: ?rl.Texture2D = null,
    s2_actor_effect_atlas: ?rl.Texture2D = null,
    dice_atlas: ?rl.Texture2D = null,
    duel_atlas: ?rl.Texture2D = null,
    s2_duel_sprites: ?rl.Texture2D = null,
    crossing_atlas: ?rl.Texture2D = null,
    crossing_view: ?*world_view.State = null,
    dice_portraits: ?rl.Texture2D = null,
    scenery_room: ?usize = null,
    scenery: ?rl.Texture2D = null,
    scripted_dialogue: ?*dialogue_presentation.List = null,
    actors: rl.Texture2D,
    dynamic_effect: battle_spell_view.DynamicTexture,
    effect_atlas: ?rl.Texture2D = null,
    floor: rl.Texture2D,
    battle_ground: ?rl.Texture2D = null,
    canvas: raylib_app.completed_canvas.Canvas,
    outgoing_canvas: rl.RenderTexture2D,
    wide_canvas: rl.RenderTexture2D,
    field_canvas: rl.RenderTexture2D,
    war_renderer: WarRenderer,
    utf8_font: ?rl.Font = null,
    party_background: ?party_view.Background = null,
    wheel_shadow_shader: ?rl.Shader = null,
    field_effect_half_shader: ?rl.Shader = null,
    post_shader: post_shader_mod.Pipeline,
    field_scratch: *field_view.FieldScratch,
    s2_effect_parts: *[journey.s2_event_runtime.max_actors][8]field_view.ActorEffectPart,

    pub fn init(init_ctx: std.process.Init, boot_state: *boot.Boot, state: *const journey.State) !Resources {
        const allocator = init_ctx.gpa;
        const package = boot_state.bundle.package;
        const content = boot_state.bundle.combat;
        const path = boot_state.path;

        var audio_player = try audio.Player.init(init_ctx, path, boot_state.bundle.region_bgm);
        errdefer audio_player.deinit();
        audio_player.setVolume(state.menu.preferences.musicVolume());
        audio_player.setEffectsVolume(state.menu.preferences.effectsVolume());

        var movie_player = movie_player_mod.MoviePlayer.init(init_ctx.io, allocator, path, audio_player.ready);
        movie_player.allow_modified = audio_player.allow_modified;
        errdefer movie_player.deinit();

        var title_media = title_view.Media.init(allocator, path, audio_player.ready);
        errdefer title_media.deinit();

        const s2_startup_logo = if (try boot_state.s2StartupLogoRgba(init_ctx.io)) |pixels| texture: {
            defer boot_state.allocator.free(pixels);
            const tex = try rl.loadTextureFromImage(.{
                .data = pixels.ptr,
                .width = boot.s2_logo_width,
                .height = boot.s2_logo_height,
                .mipmaps = 1,
                .format = .uncompressed_r8g8b8a8,
            });
            rl.setTextureFilter(tex, .point);
            break :texture tex;
        } else null;
        errdefer if (s2_startup_logo) |tex| rl.unloadTexture(tex);

        const atlas = try raylib_app.loadPointTexture(allocator, path, "atlas.png");
        errdefer rl.unloadTexture(atlas);

        const s2_actor_effect_atlas: ?rl.Texture2D = if (boot_state.bundle.s2_effect_asset) |effect| textured: {
            // Upload exactly the immutable PNG bytes already authenticated
            // by Bundle; don't reopen a mutable path after validation.
            const image = try rl.loadImageFromMemory(".png", effect.png);
            defer rl.unloadImage(image);
            if (image.width != effect.material.width or image.height != effect.material.height)
                return error.InvalidS2ActorEffectTexture;
            const texture = try rl.loadTextureFromImage(image);
            errdefer rl.unloadTexture(texture);
            if (texture.width != image.width or texture.height != image.height)
                return error.InvalidS2ActorEffectTexture;
            rl.setTextureFilter(texture, .point);
            break :textured texture;
        } else null;
        errdefer if (s2_actor_effect_atlas) |texture| rl.unloadTexture(texture);

        try package.validateAtlas(atlas.width, atlas.height);

        const field_font = if (boot_state.bundle.field_locale) |pack| font: {
            if (pack.font.len == 0) break :font null;
            const pixels = try pack.pixels(allocator);
            defer allocator.free(pixels);
            const texture = try rl.loadTextureFromImage(.{ .data = pixels.ptr, .width = @TypeOf(pack).width, .height = @intCast(pixels.len / @TypeOf(pack).width), .mipmaps = 1, .format = .uncompressed_r8g8b8a8 });
            rl.setTextureFilter(texture, .point);
            break :font texture;
        } else null;
        errdefer if (field_font) |texture| rl.unloadTexture(texture);
        const dice_atlas = if (boot_state.bundle.dice_model != null)
            try raylib_app.loadPointTexture(allocator, path, journey.dice.visual.texture_path)
        else
            null;
        errdefer if (dice_atlas) |texture| rl.unloadTexture(texture);
        if (dice_atlas) |texture| try journey.dice.visual.validateAtlas(texture.width, texture.height);

        const duel_atlas = if (boot_state.bundle.duel_art != null)
            try raylib_app.loadPointTexture(allocator, path, duel_presentation.atlas_path)
        else
            null;
        errdefer if (duel_atlas) |texture| rl.unloadTexture(texture);

        const s2_duel_sprites = raylib_app.loadPointTexture(allocator, path, "duel/duel_fighters_contact.png") catch null;
        errdefer if (s2_duel_sprites) |texture| rl.unloadTexture(texture);

        const crossing_atlas = if (boot_state.bundle.crossing_art) |model|
            try raylib_app.loadPointTexture(allocator, path, model.atlas)
        else
            null;
        errdefer if (crossing_atlas) |texture| rl.unloadTexture(texture);

        const crossing_view = if (boot_state.bundle.crossing_art) |model| view: {
            const value = try allocator.create(world_view.State);
            // shortcut: first entry starts at phase10; bind the prior world clock before canonical admission.
            value.* = world_view.State.init(model.*);
            break :view value;
        } else null;
        errdefer if (crossing_view) |view| allocator.destroy(view);

        const dice_portraits = if (boot_state.bundle.dice_model != null)
            try raylib_app.loadPointTexture(allocator, path, journey.dice.visual.portrait_texture_path)
        else
            null;
        errdefer if (dice_portraits) |texture| rl.unloadTexture(texture);
        if (dice_portraits) |texture| try journey.dice.visual.validatePortraitAtlas(texture.width, texture.height);

        if (boot_state.bundle.ui) |*font| try font.validate(atlas.width, atlas.height);

        const scripted_dialogue = if (boot_state.bundle.room_battles != null and boot_state.bundle.ui != null)
            try allocator.create(dialogue_presentation.List)
        else
            null;
        errdefer if (scripted_dialogue) |list| allocator.destroy(list);

        const actors = try raylib_app.loadPointTexture(allocator, path, "battle/actors.png");
        errdefer rl.unloadTexture(actors);
        try content.validateAtlas(actors.width, actors.height);

        var dynamic_effect = try battle_spell_view.DynamicTexture.init();
        errdefer dynamic_effect.deinit();

        const effect_atlas: ?rl.Texture2D = if (state.combat.spell_scenes != null)
            try raylib_app.loadPointTexture(allocator, path, "battle/spell_effects.png")
        else
            null;
        errdefer if (effect_atlas) |image| rl.unloadTexture(image);
        if (state.combat.spell_scenes) |packet| try packet.validate(effect_atlas.?.width, effect_atlas.?.height);

        const floor = try raylib_app.loadPointTexture(allocator, path, "battle/floor.png");
        errdefer rl.unloadTexture(floor);

        const battle_ground: ?rl.Texture2D = raylib_app.loadPointTexture(allocator, path, "battle/ground.png") catch |err| blk: {
            if (content.battlefields.len != 0) return err;
            break :blk null;
        };
        errdefer if (battle_ground) |ground| rl.unloadTexture(ground);

        var canvas = try raylib_app.completed_canvas.Canvas.init(640, 480);
        errdefer canvas.deinit();

        const outgoing_canvas = try raylib_app.loadPointCanvas(canvas.gpu.texture.width, canvas.gpu.texture.height);
        errdefer rl.unloadRenderTexture(outgoing_canvas);

        const wide_canvas = try raylib_app.loadPointCanvas(852, 480);
        errdefer rl.unloadRenderTexture(wide_canvas);

        const field_canvas = try raylib_app.loadPointCanvas(512, 432);
        errdefer rl.unloadRenderTexture(field_canvas);

        const war_renderer = try WarRenderer.init(path);
        const utf8_font = if (boot_state.bundle.ui) |ui_meta| (if (ui_meta.isUtf8()) loadUtf8Font(allocator, path, boot_state) else null) else null;
        const shader_overrides = settings_platform.loadShaderOverrides(init_ctx, boot_state.save_path);
        var post_shader = try post_shader_mod.Pipeline.initWithOverrides(init_ctx.io, allocator, init_ctx.environ_map, state.menu.preferences.shader.slice(), shader_overrides);
        errdefer post_shader.deinit();
        const field_scratch = try allocator.create(field_view.FieldScratch);
        errdefer allocator.destroy(field_scratch);
        field_scratch.* = .{};
        const s2_effect_parts = try allocator.create([journey.s2_event_runtime.max_actors][8]field_view.ActorEffectPart);
        errdefer allocator.destroy(s2_effect_parts);

        return .{
            .allocator = allocator,
            .audio_player = audio_player,
            .movie_player = movie_player,
            .title_media = title_media,
            .s2_startup_logo = s2_startup_logo,
            .atlas = atlas,
            .field_font = field_font,
            .s2_actor_effect_atlas = s2_actor_effect_atlas,
            .dice_atlas = dice_atlas,
            .duel_atlas = duel_atlas,
            .s2_duel_sprites = s2_duel_sprites,
            .crossing_atlas = crossing_atlas,
            .crossing_view = crossing_view,
            .dice_portraits = dice_portraits,
            .scripted_dialogue = scripted_dialogue,
            .actors = actors,
            .dynamic_effect = dynamic_effect,
            .effect_atlas = effect_atlas,
            .floor = floor,
            .battle_ground = battle_ground,
            .canvas = canvas,
            .outgoing_canvas = outgoing_canvas,
            .wide_canvas = wide_canvas,
            .field_canvas = field_canvas,
            .war_renderer = war_renderer,
            .utf8_font = utf8_font,
            .post_shader = post_shader,
            .field_scratch = field_scratch,
            .s2_effect_parts = s2_effect_parts,
        };
    }

    pub fn deinit(self: *Resources) void {
        self.allocator.destroy(self.s2_effect_parts);
        self.allocator.destroy(self.field_scratch);
        self.post_shader.deinit();
        if (self.utf8_font) |font| rl.unloadFont(font);
        if (self.field_effect_half_shader) |shader| rl.unloadShader(shader);
        if (self.wheel_shadow_shader) |shader| rl.unloadShader(shader);
        if (self.party_background) |background| background.deinit();
        self.war_renderer.deinit();
        rl.unloadRenderTexture(self.field_canvas);
        rl.unloadRenderTexture(self.wide_canvas);
        rl.unloadRenderTexture(self.outgoing_canvas);
        self.canvas.deinit();
        if (self.battle_ground) |ground| rl.unloadTexture(ground);
        rl.unloadTexture(self.floor);
        if (self.effect_atlas) |image| rl.unloadTexture(image);
        self.dynamic_effect.deinit();
        rl.unloadTexture(self.actors);
        if (self.scripted_dialogue) |list| self.allocator.destroy(list);
        if (self.scenery) |texture| rl.unloadTexture(texture);
        if (self.dice_portraits) |texture| rl.unloadTexture(texture);
        if (self.crossing_view) |view| self.allocator.destroy(view);
        if (self.crossing_atlas) |texture| rl.unloadTexture(texture);
        if (self.s2_duel_sprites) |texture| rl.unloadTexture(texture);
        if (self.duel_atlas) |texture| rl.unloadTexture(texture);
        if (self.dice_atlas) |texture| rl.unloadTexture(texture);
        if (self.field_font) |texture| rl.unloadTexture(texture);
        if (self.s2_actor_effect_atlas) |texture| rl.unloadTexture(texture);
        rl.unloadTexture(self.atlas);
        if (self.s2_startup_logo) |tex| rl.unloadTexture(tex);
        self.title_media.deinit();
        self.movie_player.deinit();
        self.audio_player.deinit();
        self.* = undefined;
    }

    pub fn syncAudioVolumes(self: *Resources, preferences: anytype) void {
        self.audio_player.setVolume(preferences.musicVolume());
        self.audio_player.setEffectsVolume(preferences.effectsVolume());
    }

    pub fn syncPartyBackground(self: *Resources, active: bool) !void {
        if (active) {
            if (self.party_background == null) self.party_background = try party_view.Background.capture(self.canvas.gpu.texture);
        } else if (self.party_background) |background| {
            background.deinit();
            self.party_background = null;
        }
    }

    pub fn ensureRoomScenery(self: *Resources, path: []const u8, room_index: usize, room: field.Room) !void {
        if (self.scenery_room == room_index) return;
        const next = if (room.scenery_atlas) |image_path| load: {
            const texture = try raylib_app.loadPointTexture(self.allocator, path, image_path);
            errdefer rl.unloadTexture(texture);
            try room.validateSceneryAtlas(texture.width, texture.height);
            break :load texture;
        } else null;
        if (self.scenery) |texture| rl.unloadTexture(texture);
        self.scenery = next;
        self.scenery_room = room_index;
    }

    pub fn ensureFieldEffectShader(self: *Resources, active: anytype) !void {
        if (active.session.field_effect) |effect| {
            if (active.binding.field_effect_blend != .half) return error.UnqualifiedFieldEffectBlend;
            if (effect.model.ray(0)) |ray| if (ray.semitransparent and self.field_effect_half_shader == null) {
                const shader = try rl.loadShaderFromMemory(null, field_view.effect_half_fragment);
                if (shader.id == rl.gl.rlGetShaderIdDefault()) return error.FieldEffectShaderUnavailable;
                self.field_effect_half_shader = shader;
            };
        }
    }

    pub fn ensureWheelShadowShader(self: *Resources, room_actors: []const journey.RoomActorDraw) !void {
        if (self.wheel_shadow_shader != null) return;
        for (room_actors) |actor| {
            if (actor.shadow == null) continue;
            const shader = try rl.loadShaderFromMemory(null, field_view.shadow_fragment);
            if (shader.id == rl.gl.rlGetShaderIdDefault()) return error.WheelShadowShaderUnavailable;
            const shade: f32 = @floatFromInt(field.wheel.shadow_shade);
            rl.setShaderValue(shader, rl.getShaderLocation(shader, "shade8"), &shade, .float);
            self.wheel_shadow_shader = shader;
            break;
        }
    }
};

fn collectUtf8Codepoints(allocator: std.mem.Allocator, boot_state: *const boot.Boot) ![]i32 {
    var seen: std.AutoHashMapUnmanaged(i32, void) = .empty;
    defer seen.deinit(allocator);
    var list: std.ArrayList(i32) = .empty;
    errdefer list.deinit(allocator);

    const addText = struct {
        fn run(alloc: std.mem.Allocator, map: *std.AutoHashMapUnmanaged(i32, void), out: *std.ArrayList(i32), text: []const u8) !void {
            const view = std.unicode.Utf8View.init(text) catch return;
            var it = view.iterator();
            while (it.nextCodepoint()) |cp| {
                const v: i32 = @intCast(cp);
                if (!map.contains(v)) {
                    try map.put(alloc, v, {});
                    try out.append(alloc, v);
                }
            }
        }
    }.run;

    for (32..127) |c| {
        const v: i32 = @intCast(c);
        try seen.put(allocator, v, {});
        try list.append(allocator, v);
    }
    for (boot_state.bundle.package.rooms) |room| {
        try addText(allocator, &seen, &list, room.title);
        for (room.npcs) |npc| {
            try addText(allocator, &seen, &list, npc.name);
            for (npc.pages) |page| try addText(allocator, &seen, &list, page);
        }
    }
    for (boot_state.bundle.combat.party) |member| try addText(allocator, &seen, &list, member.name);
    for (boot_state.bundle.combat.enemies) |enemy| try addText(allocator, &seen, &list, enemy.name);
    if (boot_state.seed) |seed| try addText(allocator, &seen, &list, seed.value.default_name);
    return list.toOwnedSlice(allocator);
}

fn loadUtf8Font(allocator: std.mem.Allocator, content_root: []const u8, boot_state: *const boot.Boot) ?rl.Font {
    const codepoints = collectUtf8Codepoints(allocator, boot_state) catch return null;
    defer allocator.free(codepoints);

    if (raylib_app.joinSentinelPath(allocator, content_root, "ui/font.ttf")) |packaged| {
        defer allocator.free(packaged);
        if (rl.loadFontEx(packaged, 24, codepoints)) |font| {
            if (font.texture.id != 0) return font;
        } else |_| {}
    } else |_| {}

    const fallbacks = [_][:0]const u8{
        "/System/Library/Fonts/Hiragino Sans GB.ttc",
        "/System/Library/Fonts/AppleSDGothicNeo.ttc",
        "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    };
    for (fallbacks) |candidate| {
        if (rl.loadFontEx(candidate, 24, codepoints)) |font| {
            if (font.texture.id != 0) return font;
        } else |_| {}
    }
    return null;
}
