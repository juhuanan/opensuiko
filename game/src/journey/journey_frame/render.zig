//! Scene composition and canvas/screen presentation for the journey runtime.
const std = @import("std");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const field = @import("field");
const pause = @import("pause_menu");
const boot = @import("journey_boot");
const views = @import("platform_views");
const field_view = views.field_view;
const menu_view = views.menu_view;
const overload_view = views.item_overload_view;
const battle_view = views.battle_trial_view;
const battle_entrance = @import("battle").entrance;
const ui = @import("ui");
const title_view = views.title_view;
const recovery_layer = @import("platform_recovery");
const journey = @import("journey");
const duel_presentation = @import("journey_content").duel_presentation;
const dice_view = @import("dice_view");
const side_game_view = views.side_game_view;
const world_view = @import("world_view");
const world = @import("world");
const war_view = @import("war_view");
const post_shader_mod = @import("post_shader");
const resources_mod = @import("resources.zig");
const dialogue_presentation = journey.field_dialogue_view.presentation;
const s2_views = @import("s2_views.zig");
const render_modes = @import("render_modes.zig");
const drawS2MinigameOverlay = s2_views.drawS2MinigameOverlay;
const drawS2NamingOverlay = s2_views.drawS2NamingOverlay;
const drawS2TeleportOverlay = s2_views.drawS2TeleportOverlay;
const drawS2WarScene = s2_views.drawS2WarScene;
const drawEndingScene = s2_views.drawEndingScene;

fn crossingMotion(motion: anytype) world.State {
    return .{
        .camera = .{ .x = motion.position.x, .y = motion.position.y },
        .heading = switch (motion.heading) {
            .north => .north,
            .east => .east,
            .south => .south,
            .west => .west,
        },
        .remaining = motion.remaining,
        .boat = true,
        .scripted = true,
    };
}

pub fn crossingState(state: *const journey.State) ?world.State {
    if (state.auto_travel) |active| {
        if (!active.flight) return crossingMotion(active.controller.state);
    }
    if (state.boat_travel) |active| return active.motion();
    return null;
}

const Scene = union(enum) {
    title,
    movie,
    field,
    battle,
    duel,
    war,
    ending,
    dice,
    side_game,
    s2_minigame,
    s2_naming,
    teleport,
    party_selection,
    crossing: world.State,
};

fn resolveScene(state: *const journey.State, title: pause.title.State) Scene {
    if (title.phase != .playing) return .title;
    if (state.active_movie != null) return .movie;
    if (state.dice_game != null) return .dice;
    if (state.side_game != null) return .side_game;
    if (state.s2.minigame != null) return .s2_minigame;
    if (state.s2.naming != null) return .s2_naming;
    if (state.teleport_session != null or state.s2.teleport != null) return .teleport;
    if (state.party_selection != null) return .party_selection;
    if (crossingState(state)) |motion| return .{ .crossing = motion };
    return switch (state.mode) {
        .field => .field,
        .duel => .duel,
        .war => .war,
        .ending => .ending,
        .battle, .defeat, .game_over => .battle,
    };
}

pub fn drawDialogue(list: *const dialogue_presentation.List, atlas: rl.Texture2D, field_font: ?rl.Texture2D, scale: f32, top: f32) void {
    for (list.pieces[0..list.length]) |piece| switch (piece) {
        .sprite => |sprite| {
            const rect = sprite.rect;
            rl.drawTexturePro(if (sprite.field_font) field_font.? else atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(if (sprite.mirror) -rect.w else rect.w), .height = @floatFromInt(rect.h) }, .{
                .x = @as(f32, @floatFromInt(sprite.x)) * scale,
                .y = top + @as(f32, @floatFromInt(sprite.y)) * scale,
                .width = @as(f32, @floatFromInt(sprite.width)) * scale,
                .height = @as(f32, @floatFromInt(sprite.height)) * scale,
            }, .{ .x = 0, .y = 0 }, 0, .{ .r = sprite.color[0], .g = sprite.color[1], .b = sprite.color[2], .a = 255 });
        },
        .line => |line| rl.drawLineV(
            .{ .x = @as(f32, @floatFromInt(line.x1)) * scale, .y = top + @as(f32, @floatFromInt(line.y1)) * scale },
            .{ .x = @as(f32, @floatFromInt(line.x2)) * scale, .y = top + @as(f32, @floatFromInt(line.y2)) * scale },
            .{ .r = line.red, .g = line.green, .b = line.blue, .a = 255 },
        ),
        .additive_fill => |fill| {
            rl.beginBlendMode(.additive);
            rl.drawRectangleRec(.{
                .x = @as(f32, @floatFromInt(fill.rect.x)) * scale,
                .y = top + @as(f32, @floatFromInt(fill.rect.y)) * scale,
                .width = @as(f32, @floatFromInt(fill.rect.w)) * scale,
                .height = @as(f32, @floatFromInt(fill.rect.h)) * scale,
            }, .{ .r = fill.red, .g = fill.green, .b = fill.blue, .a = 255 });
            rl.endBlendMode();
        },
        .solid_fill => |fill| rl.drawRectangleRec(.{
            .x = @as(f32, @floatFromInt(fill.rect.x)) * scale,
            .y = top + @as(f32, @floatFromInt(fill.rect.y)) * scale,
            .width = @as(f32, @floatFromInt(fill.rect.w)) * scale,
            .height = @as(f32, @floatFromInt(fill.rect.h)) * scale,
        }, .{ .r = fill.color[0], .g = fill.color[1], .b = fill.color[2], .a = 255 }),
        .styled_window => |window| ui.drawWindowAppearance(
            window.appearance,
            @intFromFloat(@as(f32, @floatFromInt(window.rect.x)) * scale),
            @intFromFloat(top + @as(f32, @floatFromInt(window.rect.y)) * scale),
            @intFromFloat(@as(f32, @floatFromInt(window.rect.w)) * scale),
            @intFromFloat(@as(f32, @floatFromInt(window.rect.h)) * scale),
        ),
    };
}

const actor_effect_parts = 8; // strict source-piece bound in Material.validate

fn effectRect(r: anytype) field.Rect {
    return .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h };
}

fn sceneActorEffect(vm: *const journey.s2_event_runtime.State, slot: u8, texture: rl.Texture2D, camera: field.CameraOffset, crop_x: i32, buffer: *[actor_effect_parts]field_view.ActorEffectPart) !?field_view.ActorEffect {
    var count: usize = 0;
    var ground_y: ?i32 = null;
    for (0..buffer.len + 1) |index| {
        const d = (try vm.effectPart(slot, index)) orelse continue;
        if (index == buffer.len or count == buffer.len) return error.S2ActorEffectPartCapacity;
        if (ground_y != null and ground_y.? != d.ground_y) return error.UnboundS2ActorEffectDepth;
        ground_y = d.ground_y;
        buffer[count] = .{
            .rect = effectRect(d.rect),
            .additive = if (d.additive) |r| effectRect(r) else null,
            .x = camera.x + @as(f32, @floatFromInt(d.x - crop_x)),
            .y = camera.y + @as(f32, @floatFromInt(d.y)),
            .width = @floatFromInt(d.width),
            .height = @floatFromInt(d.height),
        };
        count += 1;
    }
    return if (count == 0) null else .{ .atlas = texture, .parts = buffer[0..count], .ground_y = ground_y.? };
}

// Native UI coordinates are centered on 320x240. The field canvas
// presents UI at the shared 8/5 scale with a 24-pixel top letterbox.
fn partyInCanvasRect(rect: field.Rect) field.Rect {
    const x = @divTrunc((rect.x + 160) * 8, 5);
    const y = @divTrunc((rect.y + 120) * 8, 5);
    return .{
        .x = x,
        .y = y + 24,
        .w = @divTrunc((rect.x + rect.w + 160) * 8, 5) - x,
        .h = @divTrunc((rect.y + rect.h + 120) * 8, 5) - y,
    };
}

fn prepareFieldCanvas(
    context: *const ui.Context,
    boot_state: *const boot.Boot,
    state: *const journey.State,
    res: *resources_mod.Resources,
    collision: bool,
) !void {
    const package = boot_state.bundle.package;
    const room = package.rooms[state.field_state.room];
    try res.ensureRoomScenery(boot_state.path, state.field_state.room, room);

    const camera = state.fieldCamera();
    const hero: ?field_view.ExtraSprite = if (try state.scriptedFieldHero(camera)) |sprite|
        .{ .atlas = res.atlas, .rect = sprite.rect, .x = sprite.x, .y = sprite.y, .depth = sprite.depth }
    else river: {
        const story = state.field_state.progress.story.scenario orelse break :river null;
        if (room.boat_rapids == null or story.world_mode != 1) break :river null;
        const texture = res.crossing_atlas orelse break :river null;
        const model = boot_state.bundle.crossing_art.?.*;
        const heading: world.Direction = switch (state.field_state.facing) {
            .up => .north,
            .right => .east,
            .down => .south,
            .left => .west,
        };
        const clip = model.clips[model.direction_clips[@backingInt(heading)]];
        const pose = clip[(state.field_state.animation_ticks / clip[0].ticks) % clip.len].pose;
        const position = state.field_state.position(package);
        const anchor = model.anchors[pose];
        break :river .{
            .atlas = texture,
            .rect = model.poses[pose],
            .x = camera.x + position.x - @as(f32, @floatFromInt(anchor.x)),
            .y = camera.y + position.y - @as(f32, @floatFromInt(anchor.y)),
            .depth = position.y / 8.0,
        };
    };

    var room_actor_draws: [64]journey.RoomActorDraw = undefined;
    const room_actors = state.roomActorDraws(camera, &room_actor_draws);
    var party_actor_draws: [5]journey.RoomActorDraw = undefined;
    const party_actors = try state.partyActorDraws(camera, &party_actor_draws);
    const extras = &res.field_scratch.extras;
    for (room_actors, extras[0..room_actors.len]) |actor, *extra| extra.* = .{
        .atlas = res.atlas,
        .rect = actor.rect,
        .x = actor.x,
        .y = actor.y,
        .depth = actor.depth,
        .shadow = actor.shadow,
    };
    for (party_actors, extras[room_actors.len..][0..party_actors.len]) |actor, *extra| extra.* = .{
        .atlas = res.atlas,
        .rect = actor.rect,
        .x = actor.x,
        .y = actor.y,
        .depth = actor.depth,
    };
    var extra_count: usize = room_actors.len + party_actors.len;
    const effect_parts = res.s2_effect_parts;
    var hero_effect: ?field_view.ActorEffect = null;
    var native_hero_visible = true;
    var native_scene = false;
    if (state.s2.vm) |*vm| {
        const bound = if (vm.current_room) |rm| std.mem.eql(u8, rm.room_id, room.id) else false;
        const effect_atlas = if (bound) res.s2_actor_effect_atlas else null;
        native_scene = effect_atlas != null;
        const crop_x: i32 = if (vm.current_room) |rm| rm.crop_x else 0;
        native_hero_visible = if (bound) vm.effect_hero_visible orelse true else true;
        if (native_hero_visible) {
            if (effect_atlas) |texture| hero_effect = try sceneActorEffect(vm, 0, texture, camera, crop_x, &effect_parts[0]);
        }
        for (vm.actors, 0..) |actor, slot| {
            if (!actor.present or !actor.visible or (slot == 0 and effect_atlas != null)) continue;
            const effect = if (effect_atlas) |texture|
                try sceneActorEffect(vm, @intCast(slot), texture, camera, crop_x, &effect_parts[slot])
            else
                null;
            if (actor.sprite == null and effect == null) continue;
            if (!native_scene and extra_count >= field_view.legacy_extra_sprites) break;
            if (extra_count >= extras.len) return error.S2ActorDrawCapacity;
            const frame = actor.sprite;
            const ax = actor.x - crop_x;
            const pose_y_bias: i32 = if (actor.pose_mode == 2) -@as(i32, actor.pose_val & 3) else 0;
            const layer_bias: f32 = @as(f32, @floatFromInt(@as(i32, actor.layer_priority) * 64));
            extras[extra_count] = .{
                .atlas = res.atlas,
                .rect = if (frame) |f| f.rect else .{ .x = 0, .y = 0, .w = 0, .h = 0 },
                .x = camera.x + @as(f32, @floatFromInt(ax - if (frame) |f| f.anchor_x else 0)),
                .y = camera.y + @as(f32, @floatFromInt(actor.y + pose_y_bias - if (frame) |f| f.anchor_y else 0)),
                .depth = @as(f32, @floatFromInt(if (frame == null) effect.?.ground_y else vm.actorGroundY(actor))) / 8.0 + layer_bias,
                .effect = effect,
                .show_body = frame != null,
                .native_slot = if (native_scene) @intCast(slot) else null,
                .tint = .{ .r = actor.tint_rgb[0], .g = actor.tint_rgb[1], .b = actor.tint_rgb[2], .a = 255 },
                .flip_x = actor.pose_mode == 1 or (actor.pose_mode == 2 and (actor.pose_val & 1) != 0) or actor.emote_mirrored,
            };
            extra_count += 1;
        }
    }
    if (res.scripted_dialogue) |list| try state.composeFieldBattleDialogue(context.source.?.font.*, list);
    if (state.field_event) |active| try res.ensureFieldEffectShader(active);
    try res.ensureWheelShadowShader(room_actors);

    var wheel_layer: ?field_view.WheelLayer = null;
    if (room.wheel_map) |index| if (state.field_state.wheel_state) |wheel| if (wheel.clock.visible) {
        const rect = room.draws[index].rect;
        wheel_layer = .{ .draw_index = index, .projection = try field.wheel.MapProjection.init(.{ @intCast(rect.w), @intCast(rect.h) }, .{ @intFromFloat(-camera.x), @intFromFloat(-camera.y) }, wheel.map_angle) };
    };

    rl.beginTextureMode(res.field_canvas);
    defer rl.endTextureMode();
    const hero_visible = if (state.field_event) |active| (if (active.session.instance) |instance| instance.heroVisible(active.binding.content) else true) else true;
    field_view.drawScene(context, &state.field_state, package, res.atlas, res.scenery orelse res.atlas, collision, camera, extras[0..extra_count], hero, hero_visible and native_hero_visible, hero_effect, native_scene, wheel_layer, res.wheel_shadow_shader, res.field_scratch);
    if (state.s1_vm) |*vm| {
        if (vm.fade_alpha > 0) {
            rl.drawRectangle(0, 0, res.field_canvas.texture.width, res.field_canvas.texture.height, .{ .r = 0, .g = 0, .b = 0, .a = vm.fade_alpha });
        }
        if (vm.active_dialogue) |dlg| {
            context.window(12, 270, 488, 134);
            if (dlg.speaker.len > 0) context.text(dlg.speaker, 24, 278, 16, .gold);
            context.text(dlg.text, 24, 302, field.dialogueTextSize(dlg.text), .ray_white);
            context.text("Z/Enter: continue    X: cancel", 268, 380, 10, .light_gray);
        }
    }
    if (state.s2.vm) |*vm| {
        const crop_x: i32 = if (vm.current_room) |rm| rm.crop_x else 0;
        for (vm.actors) |actor| {
            if (!actor.present or !actor.visible or actor.emote_ticks == 0) continue;
            const ex: i32 = @intFromFloat(@round(camera.x + @as(f32, @floatFromInt(actor.x - crop_x)) - 6));
            const ey: i32 = @intFromFloat(@round(camera.y + @as(f32, @floatFromInt(actor.y)) - 42));
            rl.drawRectangle(ex - 2, ey - 2, 16, 16, .{ .r = 250, .g = 250, .b = 255, .a = 235 });
            rl.drawRectangleLines(ex - 2, ey - 2, 16, 16, .{ .r = 24, .g = 32, .b = 64, .a = 255 });
            const glyph: []const u8 = switch (actor.emote_id) {
                1 => "!",
                2 => "?",
                3 => "...",
                7 => if (actor.emote_mirrored) "!!" else "!",
                else => "*",
            };
            context.text(glyph, ex + 2, ey, 12, if (actor.emote_id == 1 or actor.emote_id == 7) .red else .dark_blue);
        }
        if (vm.fade_alpha > 0) {
            const white_fade = (vm.fade_mode == 3 or vm.fade_mode == 4);
            const c: u8 = if (white_fade) 255 else 0;
            rl.drawRectangle(0, 0, res.field_canvas.texture.width, res.field_canvas.texture.height, .{
                .r = c,
                .g = c,
                .b = c,
                .a = vm.fade_alpha,
            });
        }
        if (vm.active_dialogue) |dlg| {
            context.window(12, 270, 488, 134);
            const text_x: i32 = if (dlg.portrait != null) 98 else 24;
            if (dlg.portrait) |rect| {
                rl.drawRectangle(20, 280, rect.w + 4, rect.h + 4, .{ .r = 12, .g = 16, .b = 32, .a = 255 });
                rl.drawRectangleLines(20, 280, rect.w + 4, rect.h + 4, .gold);
                rl.drawTextureRec(res.atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{ .x = 22, .y = 282 }, .white);
            }
            if (dlg.speaker.len > 0) context.text(dlg.speaker, text_x, 278, 16, .gold);
            const shown = dlg.text[0..dlg.revealedLength(state.field_state.scene_ticks)];
            context.text(shown, text_x, 302, field.dialogueTextSize(dlg.text), .ray_white);
            context.text("Z/Enter: continue    X: cancel", 268, 380, 10, .light_gray);
        } else if (vm.active_choice) |choice| {
            context.window(72, 240, 368, 36 + @as(i32, choice.count) * 28);
            context.text("Choose:", 88, 250, 14, .gold);
            for (0..choice.count) |ci| {
                const y: i32 = 274 + @as(i32, @intCast(ci)) * 28;
                const selected = ci == choice.cursor;
                if (selected) {
                    rl.drawRectangle(84, y - 3, 344, 24, .{ .r = 38, .g = 56, .b = 112, .a = 220 });
                    context.text(">", 90, y, 16, .gold);
                }
                context.text(choice.options[ci], 108, y, 16, if (selected) .gold else .ray_white);
            }
        }
    }
    if (res.scripted_dialogue) |list| drawDialogue(list, res.atlas, res.field_font, 8.0 / 5.0, 24.0);
    if (state.field_event) |active| if (active.session.fadeOverlay()) |fade| {
        // Subtract the overlay from the field colour and keep the canvas alpha.
        rl.gl.rlSetBlendFactorsSeparate(1, 1, 0, 1, 0x800B, 0x8006);
        rl.beginBlendMode(.custom_separate);
        rl.drawRectangle(0, 0, res.field_canvas.texture.width, res.field_canvas.texture.height, .{
            .r = fade.color[0],
            .g = fade.color[1],
            .b = fade.color[2],
            .a = 255,
        });
        rl.endBlendMode();
    };
    if (state.field_event) |active| if (active.session.field_effect) |effect| field_view.drawEffect(effect.model, res.field_effect_half_shader);
    if (state.mode == .field) if (state.s2.program_stage) |*d| if (state.s2.vm) |*vm| if (d.partyView(vm, journey.s2_event_runtime.activePartySlots(&state.combat))) |v| {
        // Read the lines already published by the same worker. Shared UI
        // font/layout only: no fabricated face, ready prompt or S2 sound.
        const box = partyInCanvasRect(v.outline orelse v.rect);
        if (v.outline != null) {
            rl.drawRectangleLines(box.x, box.y, box.w, box.h, .light_gray);
        } else {
            context.window(box.x, box.y, box.w, box.h);
            if (v.lines) |line| {
                context.text(line.name.text.slice(), box.x + 5, box.y + 3, 14, .ray_white);
                context.text(&line.role, box.x + 5, box.y + 22, 14, .ray_white);
            }
        }
    };
    if (state.menu.phase != .closed) {
        const item_names: @TypeOf(state.shared_items) = if (state.menu.phase == .items or state.menu.phase == .shared_items)
            state.sharedItemNames()
        else
            @splat(null);
        menu_view.draw(&state.menu, &state.field_state, room, &item_names, context);
    }
    if (state.item_overload != null) try overload_view.draw(state, context);
}

fn prepareSubRenderers(
    context: *const ui.Context,
    boot_state: *const boot.Boot,
    state: *const journey.State,
    res: *resources_mod.Resources,
    scene: Scene,
    collision: bool,
) !void {
    switch (scene) {
        // Keep the retained field canvas current under field overlays.
        .field, .side_game, .s2_minigame, .teleport => try prepareFieldCanvas(context, boot_state, state, res, collision),
        .war => if (state.active_war) |*active| try res.war_renderer.prepare(res.allocator, &active.session.engine, active.session.command_index, context),
        .battle => battle_view.prepare(context, &state.combat, res.actors, res.floor, res.battle_ground, res.effect_atlas, &res.dynamic_effect),
        else => {},
    }
}

fn drawActiveScene(
    self: *Presentation,
    context: *const ui.Context,
    boot_state: *const boot.Boot,
    state: *const journey.State,
    title: pause.title.State,
    res: *resources_mod.Resources,
    scene: Scene,
) !void {
    switch (scene) {
        .title => {
            if (title.phase == .movie and title.movie_stage == .logo) if (res.s2_startup_logo) |logo| {
                rl.drawTextureEx(logo, .{ .x = 0, .y = 0 }, 0, 2, .white);
                return;
            };
            if (title.phase != .movie or !res.movie_player.draw()) {
                title_view.drawWithMedia(title, state.data.title, context, &res.title_media);
            }
        },
        .movie => {
            if (!res.movie_player.draw()) {
                rl.drawRectangle(0, 0, 640, 480, .black);
                if (state.active_movie) |mv| {
                    context.panel(120, 190, 400, 92);
                    context.numberText("Cutscene FMV: {s}", .{mv.id}, 148, 212, 18, .gold);
                    context.text("Press Confirm / Cancel to continue.", 148, 246, 14, .ray_white);
                }
            }
        },
        .dice => try render_modes.drawDiceScene(context, boot_state, state, state.dice_game.?, res),
        .side_game => side_game_view.draw(context, state),
        .s2_minigame => if (state.s2.minigame) |*session| drawS2MinigameOverlay(context, session),
        .s2_naming => if (state.s2.naming) |prompt| drawS2NamingOverlay(context, prompt),
        .teleport => {
            if (state.s2.teleport) |menu| {
                drawS2TeleportOverlay(context, menu);
            } else if (state.teleport_session) |session| {
                render_modes.drawTeleportOverlay(context, session);
            }
        },
        .party_selection => try render_modes.drawPartySelectionScene(context, state, state.party_selection.?, res),
        .crossing => |motion| try render_modes.drawCrossingScene(boot_state, res, motion),
        .field => {
            rl.drawTextureRec(res.field_canvas.texture, .{ .x = 0, .y = 0, .width = 512, .height = -432 }, .{ .x = 64, .y = 0 }, .white);
            if (state.episodeObjective()) |guide| {
                context.panel(6, 440, 628, 34);
                context.text(guide, 14, 450, 13, .gold);
            }
        },
        .duel => render_modes.drawDuelScene(self, context, boot_state, state, res),
        .war => {
            if (state.s2.active_war) |*s2_war| {
                drawS2WarScene(context, s2_war);
            } else if (state.active_war != null) {
                rl.drawTexturePro(
                    res.war_renderer.canvas.texture,
                    .{ .x = 0, .y = 0, .width = @floatFromInt(war_view.width), .height = -@as(f32, @floatFromInt(war_view.height)) },
                    .{ .x = 0, .y = 0, .width = 640, .height = 480 },
                    .{ .x = 0, .y = 0 },
                    0,
                    .white,
                );
            }
        },
        .ending => drawEndingScene(context, state, res),
        .battle => render_modes.drawBattleScene(context, state, res),
    }
}

const drawBattleWipe = render_modes.drawBattleWipe;

pub const Presentation = struct {
    fade: recovery_layer.display.ModeFade = .{},
    presented_mode: ?journey.Mode = null,
    has_battle_field_frame: bool = false,
    has_rendered_canvas: bool = false,
    last_collision: bool = false,
    last_menu_phase: pause.Phase = .closed,
    last_use_wide: bool = false,
    last_title_phase: @FieldType(pause.title.State, "phase") = .movie,
    last_title_slot: usize = 0,
    last_movie_frame: ?usize = null,
    cached_duel_valid: bool = false,
    cached_duel_left: ?field.Rect = null,
    cached_duel_right: ?field.Rect = null,
    shader_time: f32 = 0.0,
    frame_counter: i32 = 0,
    subframe_index: i32 = 0,

    pub fn present(
        self: *Presentation,
        boot_state: *const boot.Boot,
        state: *const journey.State,
        title: pause.title.State,
        res: *resources_mod.Resources,
        recovery: *recovery_layer.Recovery,
        gameplay_ticks: u8,
        title_ticks: u8,
        collision: bool,
        frame_seconds: f32,
        effective_hz: i32,
    ) !void {
        const scene = resolveScene(state, title);
        const screen_w = rl.getScreenWidth();
        const screen_h = rl.getScreenHeight();
        const use_wide = state.menu.preferences.widescreen and screen_w >= 852 and screen_h >= 480;
        const frame_source: rl.Rectangle = .{ .x = 0, .y = 0, .width = 640, .height = -480 };

        if (scene != .duel) self.cached_duel_valid = false;
        const title_dirty = scene == .title and (title_ticks > 0 or
            title.phase != self.last_title_phase or
            title.slot != self.last_title_slot or
            res.movie_player.loaded_frame != self.last_movie_frame);

        const scene_dirty = !self.has_rendered_canvas or
            gameplay_ticks > 0 or
            title_dirty or
            collision != self.last_collision or
            state.menu.phase != self.last_menu_phase or
            use_wide != self.last_use_wide;

        if (scene_dirty) {
            const context: ui.Context = .{
                .source = if (boot_state.bundle.ui) |*font| .{ .font = font, .atlas = res.atlas } else null,
                .utf8_font = res.utf8_font,
                .language_atlas = res.field_font,
                .appearance = if (scene != .title)
                    (if (state.field_state.progress.story.scenario) |story| story.window_appearance else .{})
                else
                    .{},
            };
            try res.syncPartyBackground(scene == .party_selection);
            try prepareSubRenderers(&context, boot_state, state, res, scene, collision);

            const next_mode: ?journey.Mode = if (scene != .title)
                (if (state.mode == .defeat) .battle else state.mode)
            else
                null;
            self.fade.advance(gameplay_ticks);
            if (next_mode == null) {
                self.fade = .{};
                self.has_battle_field_frame = false;
            } else if (self.presented_mode != null and next_mode != self.presented_mode) {
                self.has_battle_field_frame = self.presented_mode == .field and next_mode == .battle and state.combat.phase == .entering;
                if (self.has_battle_field_frame or !self.fade.showsOutgoing()) {
                    rl.beginTextureMode(res.outgoing_canvas);
                    defer rl.endTextureMode();
                    rl.clearBackground(.black);
                    rl.drawTextureRec(res.canvas.gpu.texture, frame_source, .{ .x = 0, .y = 0 }, .white);
                }
                if (self.has_battle_field_frame) self.fade = .{} else self.fade.begin();
            }
            self.presented_mode = next_mode;
            {
                // Commit the actual scene target only after every draw succeeds.
                // This is the port canvas, not an S2 resident's native draw page.
                const pass = try res.canvas.begin(null, if (scene == .battle) .{ .shared_battle = &state.combat } else .{ .journey_scene = state });
                errdefer res.canvas.abort(pass);
                rl.clearBackground(.black);
                try drawActiveScene(self, &context, boot_state, state, title, res, scene);
                if (self.has_battle_field_frame and scene == .battle and state.combat.phase == .entering) {
                    if (battle_entrance.wipeRadius(state.combat.camera_ticks)) |radius| drawBattleWipe(res.outgoing_canvas.texture, radius);
                }
                _ = try res.canvas.finish(pass);
            }

            const frame = if (self.fade.showsOutgoing()) res.outgoing_canvas.texture else res.canvas.gpu.texture;
            if (use_wide) {
                const vp_frame = pause.viewport.CameraFrame.compute(.widescreen_16_9, 320, 240, 160, 120);
                const offset_x: f32 = @floatFromInt(vp_frame.worldToScreenX(0) * 2);
                const offset_y: f32 = @floatFromInt(vp_frame.worldToScreenY(0) * 2);
                rl.beginTextureMode(res.wide_canvas);
                defer rl.endTextureMode();
                rl.clearBackground(.black);
                rl.drawTextureRec(frame, frame_source, .{ .x = offset_x, .y = offset_y }, .white);
            }
            self.has_rendered_canvas = true;
            self.last_collision = collision;
            self.last_menu_phase = state.menu.phase;
            self.last_use_wide = use_wide;
            self.last_title_phase = title.phase;
            self.last_title_slot = title.slot;
            self.last_movie_frame = res.movie_player.loaded_frame;
        }

        const frame = if (self.fade.showsOutgoing()) res.outgoing_canvas.texture else res.canvas.gpu.texture;
        const fit_screen = state.menu.preferences.scaling == .fit;
        const layout = recovery.layoutScaled(if (use_wide) .journey_widescreen else .journey, .{ .width = screen_w, .height = screen_h }, fit_screen);
        const present_tex = if (use_wide) res.wide_canvas.texture else frame;
        const present_src: rl.Rectangle = if (use_wide) .{ .x = 0, .y = 0, .width = 852, .height = -480 } else frame_source;

        const render_w = rl.getRenderWidth();
        const render_h = rl.getRenderHeight();
        const scale_x: f32 = if (screen_w > 0) @as(f32, @floatFromInt(render_w)) / @as(f32, @floatFromInt(screen_w)) else 1.0;
        const scale_y: f32 = if (screen_h > 0) @as(f32, @floatFromInt(render_h)) / @as(f32, @floatFromInt(screen_h)) else 1.0;

        self.shader_time += @min(@max(frame_seconds, 0.0), 0.1);
        self.frame_counter +%= 1;
        const subframe_count: i32 = @max(1, @min(4, @divTrunc(effective_hz + 30, 60)));
        if (gameplay_ticks > 0 or subframe_count <= 1) {
            self.subframe_index = 0;
        } else {
            self.subframe_index = @mod(self.subframe_index + 1, subframe_count);
        }

        const opacity = self.fade.alpha();
        const bright: u8 = 255 - opacity;
        const post_params: post_shader_mod.PresentParams = .{
            .source_tex = present_tex,
            .source_rect = present_src,
            .dest_rect = rl.Rectangle{
                .x = @floatFromInt(layout.x),
                .y = @floatFromInt(layout.y),
                .width = @floatFromInt(layout.width),
                .height = @floatFromInt(layout.height),
            },
            .logical_w = if (use_wide) @as(f32, 426.0) else @as(f32, 320.0),
            .logical_h = @as(f32, 240.0),
            .render_scale_x = scale_x,
            .render_scale_y = scale_y,
            .time_seconds = self.shader_time,
            .frame_index = self.frame_counter,
            .subframe_index = self.subframe_index,
            .subframe_count = subframe_count,
            .source_dirty = scene_dirty,
            .tint = rl.Color{ .r = bright, .g = bright, .b = bright, .a = 255 },
        };

        res.post_shader.preparePasses(post_params);

        {
            rl.beginDrawing();
            defer rl.endDrawing();
            rl.clearBackground(.black);
            res.post_shader.drawFinal(post_params);

            if (res.post_shader.tickStatus(frame_seconds)) |toast| {
                var zbuf: [132]u8 = @splat(0);
                const n = @min(toast.len, 128);
                @memcpy(zbuf[0..n], toast[0..n]);
                const text_w = rl.measureText(zbuf[0..n :0], 16);
                const tx = layout.x + 14;
                const ty = layout.y + 12;
                rl.drawRectangle(tx - 8, ty - 5, text_w + 16, 26, .{ .r = 10, .g = 14, .b = 26, .a = 210 });
                rl.drawRectangleLines(tx - 8, ty - 5, text_w + 16, 26, .{ .r = 212, .g = 175, .b = 76, .a = 220 });
                rl.drawText(zbuf[0..n :0], tx, ty, 16, .ray_white);
            }
            res.post_shader.drawTunerOverlay(screen_w, layout.y);
        }

        res.post_shader.recordPreviousFrame(post_params);
    }
};

pub fn showStartupError(err: anyerror, path: []const u8, cause: ?anyerror) !void {
    raylib_app.initWindow(.{
        .width = 800,
        .height = 420,
        .title = "Suikoden - content unavailable",
        .target_fps = 30,
        .disable_exit_key = false,
    }) catch return err;
    defer rl.closeWindow();
    const context: ui.Context = .{};
    while (!rl.windowShouldClose()) {
        rl.beginDrawing();
        rl.clearBackground(.black);
        context.text("The adventure could not start.", 32, 40, 28, .gold);
        if (path.len != 0) {
            context.numberText("File: {s}", .{path}, 32, 100, 19, .ray_white);
            context.numberText("Cause: {s}", .{@errorName(cause orelse err)}, 32, 132, 19, .ray_white);
        } else {
            context.numberText("Reason: {s}", .{@errorName(err)}, 32, 112, 19, .ray_white);
        }
        context.text("The content package may be missing or incompatible.", 32, 180, 19, .ray_white);
        context.text("Restore the complete content package and reopen the game.", 32, 214, 18, .light_gray);
        context.text("Existing saves have been kept. Close this window to exit.", 32, 300, 18, .light_gray);
        rl.endDrawing();
    }
}
