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
const endings = @import("endings");
const post_shader_mod = @import("post_shader");
const resources_mod = @import("resources.zig");
const dialogue_presentation = journey.field_dialogue_view.presentation;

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
    if (state.s2_minigame != null) return .s2_minigame;
    if (state.s2_naming != null) return .s2_naming;
    if (state.teleport_session != null or state.s2_teleport != null) return .teleport;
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

fn findPortraitRect(rooms: anytype, prefix: []const u8) ?field.Rect {
    const rb = rooms orelse return null;
    for (rb.bindings) |binding| {
        for (binding.dialogue.images) |image| {
            if (std.mem.startsWith(u8, image.id, prefix)) return image.atlas_rect;
        }
    }
    return null;
}

fn findS2PortraitRect(state: *const journey.State, fighter_name: []const u8, is_player: bool) ?field.Rect {
    const vm = &(state.s2_vm orelse return null);
    for (vm.actors) |actor| {
        if (actor.present and actor.portrait != null) {
            if (std.ascii.eqlIgnoreCase(actor.name, fighter_name)) return actor.portrait;
            if (is_player and actor.char_id == 1) return actor.portrait;
        }
    }
    for (vm.packet.rooms) |room| {
        for (room.actors) |actor| {
            if (actor.portrait) |rect| {
                if (std.ascii.eqlIgnoreCase(actor.name, fighter_name)) return rect;
                if (is_player and actor.char_id == 1) return rect;
            }
        }
    }
    return null;
}

fn drawDuelFighterCard(
    context: *const ui.Context,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    name: []const u8,
    fighter: journey.duel.FighterState,
    atlas: rl.Texture2D,
    portrait_rect: ?field.Rect,
    is_player: bool,
) void {
    context.window(x, y, w, h);
    const frame_x = x + 12;
    const frame_y = y + 12;
    ui.framedRect(frame_x - 1, frame_y - 1, 130, 130, .{ .r = 16, .g = 22, .b = 36, .a = 255 }, if (is_player) .gold else .{ .r = 210, .g = 90, .b = 90, .a = 255 });
    if (portrait_rect) |rect| {
        rl.drawTexturePro(
            atlas,
            .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) },
            .{ .x = @floatFromInt(frame_x), .y = @floatFromInt(frame_y), .width = 128, .height = 128 },
            .{ .x = 0, .y = 0 },
            0,
            .white,
        );
    }
    const info_x = frame_x + 140;
    context.text(name, info_x, y + 16, 17, if (is_player) .gold else .ray_white);
    context.text(if (is_player) "Ally" else "Challenger", info_x, y + 38, 12, .light_gray);
    drawDuelHealth(info_x, y + 66, 138, fighter);
    context.numberText("HP {d}/{d}", .{ fighter.hp, fighter.maximum_hp }, info_x, y + 88, 15, .ray_white);
    context.numberText("ATK {d}  DEF {d}", .{ fighter.attack, fighter.defense }, info_x, y + 114, 13, .light_gray);
}

fn drawDuelHealth(bar_x: i32, bar_y: i32, bar_w: i32, fighter: journey.duel.FighterState) void {
    drawDuelHealthFill(bar_x, bar_y, bar_w, 14, fighter);
    rl.drawRectangleLines(bar_x, bar_y, bar_w, 14, .light_gray);
}

fn drawDuelHealthFill(bar_x: i32, bar_y: i32, bar_w: i32, bar_h: i32, fighter: journey.duel.FighterState) void {
    rl.drawRectangle(bar_x, bar_y, bar_w, bar_h, .{ .r = 35, .g = 18, .b = 22, .a = 255 });
    const clamped_hp = @max(@as(i32, 0), @min(fighter.hp, fighter.maximum_hp));
    const fill_w: i32 = if (fighter.maximum_hp > 0) @intCast(@divTrunc(@as(i64, clamped_hp) * bar_w, fighter.maximum_hp)) else 0;
    const fill_color: rl.Color = if (clamped_hp * 4 <= fighter.maximum_hp)
        .{ .r = 220, .g = 60, .b = 60, .a = 255 }
    else if (clamped_hp * 2 <= fighter.maximum_hp)
        .{ .r = 230, .g = 190, .b = 50, .a = 255 }
    else
        .{ .r = 65, .g = 200, .b = 95, .a = 255 };
    if (fill_w > 0) rl.drawRectangle(bar_x, bar_y, fill_w, bar_h, fill_color);
}

fn drawDuelStage(context: *const ui.Context, scene: duel_presentation.Scene, atlas: rl.Texture2D, duel_state: journey.duel.State, elapsed: u64) void {
    if (scene.backdrop) |backdrop| {
        rl.drawTexturePro(atlas, .{
            .x = @floatFromInt(backdrop.x),
            .y = @floatFromInt(backdrop.y),
            .width = @floatFromInt(backdrop.w),
            .height = @floatFromInt(backdrop.h),
        }, .{ .x = 12, .y = 48, .width = duel_presentation.width, .height = duel_presentation.height }, .{ .x = 0, .y = 0 }, 0, .white);
    } else {
        context.window(12, 48, duel_presentation.width, duel_presentation.height);
    }
    for ([_]journey.duel.Side{ .player, .opponent }) |side| {
        const frame = scene.frame(duel_state, side, elapsed);
        if (!frame.visible) continue;
        const rect = frame.rect;
        const hit_flash = if (duel_state.last_hit) |hit| hit.target == side and hit.damage > 0 else false;
        rl.drawTexturePro(atlas, .{
            .x = @floatFromInt(rect.x),
            .y = @floatFromInt(rect.y),
            .width = @floatFromInt(if (frame.mirror) -rect.w else rect.w),
            .height = @floatFromInt(rect.h),
        }, .{
            .x = @floatFromInt(12 + frame.x),
            .y = @floatFromInt(48 + frame.y),
            .width = @floatFromInt(rect.w),
            .height = @floatFromInt(rect.h),
        }, .{ .x = 0, .y = 0 }, 0, if (frame.flash or hit_flash) .red else .white);
    }
    for (duel_state.fighters, duel_state.duel.fighters, [_]i32{ 24, 480 }, 0..) |fighter, profile, x, side| {
        context.panel(x - 4, 52, 139, if (scene.gauges != null) 53 else 39);
        context.text(profile.name, x, 55, 14, .ray_white);
        if (scene.gauges) |gauges| {
            const gauge = gauges[side];
            const y = 70;
            // The two orientations have the same opening with different left margins.
            drawDuelHealthFill(x + (if (side == 0) @as(i32, 4) else 9), y + 21, 115, 6, fighter);
            rl.drawTextureRec(atlas, .{
                .x = @floatFromInt(gauge.x),
                .y = @floatFromInt(gauge.y),
                .width = @floatFromInt(gauge.w),
                .height = @floatFromInt(gauge.h),
            }, .{ .x = @floatFromInt(x), .y = y }, .white);
        } else {
            drawDuelHealth(x, 74, 130, fighter);
        }
    }
}

fn drawDialogue(list: *const dialogue_presentation.List, atlas: rl.Texture2D, field_font: ?rl.Texture2D, scale: f32, top: f32) void {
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
    if (state.s2_vm) |*vm| {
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
    if (state.s2_vm) |*vm| {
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
    if (state.mode == .field) if (state.s2_program_stage) |*d| if (state.s2_vm) |*vm| if (d.partyView(vm, journey.s2_event_runtime.activePartySlots(&state.combat))) |v| {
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
        menu_view.draw(state.menu, state.field_state, room, &item_names, context);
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
        .battle => battle_view.prepare(context, state.combat, res.actors, res.floor, res.battle_ground, res.effect_atlas, &res.dynamic_effect),
        else => {},
    }
}

fn drawDiceScene(context: *const ui.Context, boot_state: *const boot.Boot, state: *const journey.State, active: anytype, res: *resources_mod.Resources) !void {
    if (journey.dice.usesModel(state)) {
        const model = boot_state.bundle.dice_model.?.*;
        if (active.cursor) |cursor| dice_view.drawCursor(model, cursor);
        if (active.frame) |frame| dice_view.draw(model, frame.poses, res.dice_atlas.?);
        if (active.hud != null) dice_view.drawPortraits(model, res.dice_portraits.?);
        try dice_view.compose(active, model, context.source.?.font.*, res.scripted_dialogue.?);
        drawDialogue(res.scripted_dialogue.?, res.atlas, res.field_font, 2, 0);
    } else side_game_view.drawDice(context, state);
}

fn drawTeleportOverlay(context: *const ui.Context, session: anytype) void {
    const catalogue = journey.travel.teleport.catalogue;
    var buffer: [catalogue.max_destinations]u8 = undefined;
    const destinations = session.eligible(&buffer);
    const start = @as(usize, session.state.page) * catalogue.rows_per_page;
    context.panel(98, 42, 444, 376);
    context.text("Travel to a destination", 126, 58, 23, .gold);
    if (destinations.len == 0) context.text("No destinations are available yet.", 126, 104, 17, .ray_white);
    for (destinations[start..@min(start + catalogue.rows_per_page, destinations.len)], 0..) |index, row| {
        context.numberText("{s}{s}", .{ if (row == session.state.row) "> " else "  ", session.viki.destinations[index].name }, 126, 104 + @as(i32, @intCast(row)) * 28, 18, .ray_white);
    }
    context.text(if (destinations.len > catalogue.rows_per_page) "Left/Right: Page    Cancel: Return" else "Cancel: Return", 126, 379, 16, .gold);
}

fn drawS2MinigameOverlay(context: *const ui.Context, session: *const journey.s2_minigames.Session) void {
    const mg = journey.s2_minigames;
    context.window(28, 28, 584, 424);
    context.text(session.title(), 48, 44, 22, .gold);
    context.numberText("Score: {d}", .{session.score}, 468, 48, 17, .sky_blue);

    // Visual stage viewport (x=48..592, y=80..326)
    const sx: i32 = 48;
    const sy: i32 = 80;
    const sw: i32 = 544;
    const sh: i32 = 246;
    rl.drawRectangle(sx, sy, sw, sh, .{ .r = 16, .g = 24, .b = 40, .a = 255 });
    rl.drawRectangleLines(sx, sy, sw, sh, .{ .r = 168, .g = 140, .b = 76, .a = 220 });

    switch (session.kind) {
        .cook_off => {
            // Kitchen hall & 4 judge podiums with taste preferences + scorecards
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, 86, .{ .r = 64, .g = 38, .b = 24, .a = 255 }, .{ .r = 40, .g = 24, .b = 18, .a = 255 });
            for (mg.cook_judges, 0..) |j, ji| {
                const jx = sx + 14 + @as(i32, @intCast(ji)) * 132;
                rl.drawRectangle(jx, sy + 10, 120, 68, .{ .r = 26, .g = 34, .b = 58, .a = 240 });
                rl.drawRectangleLines(jx, sy + 10, 120, 68, .gold);
                context.text(j.name, jx + 8, sy + 16, 13, .gold);
                context.text(j.taste_label, jx + 8, sy + 34, 10, .light_gray);
                if (session.phase == .result) {
                    context.numberText("Score: {d}/15", .{session.judge_scores[ji]}, jx + 8, sy + 54, 12, .sky_blue);
                }
            }
            const course_lbl: []const u8 = switch (session.stage) {
                0 => "Course 1/3: Appetizer",
                1 => "Course 2/3: Main Dish",
                else => "Course 3/3: Dessert",
            };
            context.text(course_lbl, sx + 16, sy + 96, 15, .gold);
            const list = session.currentCookList();
            for (list, 0..) |dish, di| {
                const col: i32 = @intCast(di / 4);
                const row: i32 = @intCast(di % 4);
                const dx = sx + 18 + col * 260;
                const dy = sy + 122 + row * 24;
                const sel = (session.cursor % list.len) == di and session.phase == .active;
                if (sel) rl.drawRectangle(dx - 4, dy - 2, 246, 20, .{ .r = 48, .g = 72, .b = 124, .a = 200 });
                context.numberText("{s}{s}", .{ if (sel) "> " else "  ", dish.name }, dx, dy, 13, if (sel) .gold else .ray_white);
            }
            context.numberText("Seasoning (Left/Right): < {s} >", .{mg.seasonings[session.seasoning_cursor % 4]}, sx + 16, sy + 222, 13, .sky_blue);
        },
        .fishing => {
            // River water + shore + animated bobber + progress & tension meters
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, 70, .{ .r = 66, .g = 112, .b = 176, .a = 255 }, .{ .r = 128, .g = 174, .b = 212, .a = 255 });
            rl.drawRectangleGradientV(sx + 1, sy + 71, sw - 2, sh - 72, .{ .r = 22, .g = 86, .b = 148, .a = 255 }, .{ .r = 12, .g = 42, .b = 88, .a = 255 });
            const bob_x = sx + 272;
            const bob_y: i32 = sy + 132 + (if (session.fish_stage == .biting) @as(i32, 12) else @as(i32, @intCast((session.ticks / 10) % 4)));
            rl.drawLine(sx + 60, sy + 54, bob_x, bob_y, .light_gray);
            rl.drawCircle(bob_x, bob_y, 7, if (session.fish_stage == .biting) .red else .orange);
            if (session.fish_stage == .biting or session.fish_stage == .reeling) {
                rl.drawCircleLines(bob_x, bob_y, 16 + @as(f32, @floatFromInt(session.ticks % 16)), .sky_blue);
            }
            // Catch Progress & Line Tension bars
            context.text("Reel Progress", sx + 20, sy + 186, 12, .ray_white);
            rl.drawRectangle(sx + 120, sy + 186, 200, 14, .dark_gray);
            rl.drawRectangle(sx + 120, sy + 186, @as(i32, @min(session.fish_progress, 100)) * 2, 14, .sky_blue);
            context.text("Line Tension", sx + 20, sy + 210, 12, .ray_white);
            rl.drawRectangle(sx + 120, sy + 210, 200, 14, .dark_gray);
            rl.drawRectangle(sx + 120, sy + 210, @as(i32, @min(session.fish_tension, 100)) * 2, 14, if (session.fish_tension > 70) .red else .orange);
        },
        .dance => {
            // Theater spotlight stage + visual directional prompt track
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 46, .g = 22, .b = 64, .a = 255 }, .{ .r = 18, .g = 12, .b = 30, .a = 255 });
            rl.drawEllipse(sx + 272, sy + 190, 180, 32, .{ .r = 212, .g = 175, .b = 76, .a = 64 });
            context.numberText("Stage {d} / 3", .{@min(session.stage + 1, 3)}, sx + 224, sy + 18, 18, .gold);
            const total: usize = @max(@as(usize, 1), session.dance_len);
            const step_w: i32 = 60;
            const start_x: i32 = sx + @divTrunc(sw - @as(i32, @intCast(total)) * step_w, 2);
            for (0..total) |i| {
                const bx = start_x + @as(i32, @intCast(i)) * step_w;
                const by = sy + 92;
                const done = i < session.dance_pos;
                const current = i == session.dance_pos and session.phase == .active;
                const bg: rl.Color = if (done) .{ .r = 36, .g = 132, .b = 76, .a = 255 } else if (current) .{ .r = 196, .g = 152, .b = 36, .a = 255 } else .{ .r = 42, .g = 48, .b = 72, .a = 255 };
                rl.drawRectangle(bx, by, 50, 50, bg);
                rl.drawRectangleLines(bx, by, 50, 50, if (current) .ray_white else .gold);
                const glyph: []const u8 = switch (session.dance_seq[i]) {
                    .up => "UP",
                    .down => "DN",
                    .left => "LT",
                    .right => "RT",
                };
                context.text(glyph, bx + 13, by + 17, 16, .ray_white);
            }
        },
        .whack_a_mole => {
            // 4-hole dirt meadow + active mole + countdown timer bar
            rl.drawRectangle(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 42, .g = 76, .b = 42, .a = 255 });
            const holes = [4]struct { x: i32, y: i32, lbl: []const u8 }{
                .{ .x = sx + 272, .y = sy + 64, .lbl = "UP" },
                .{ .x = sx + 272, .y = sy + 176, .lbl = "DOWN" },
                .{ .x = sx + 148, .y = sy + 120, .lbl = "LEFT" },
                .{ .x = sx + 396, .y = sy + 120, .lbl = "RIGHT" },
            };
            for (holes, 0..) |h, hi| {
                rl.drawEllipse(h.x, h.y, 44, 20, .{ .r = 34, .g = 24, .b = 18, .a = 255 });
                if (session.phase == .active and session.mole_hole == hi) {
                    rl.drawCircle(h.x, h.y - 12, 18, .{ .r = 166, .g = 112, .b = 64, .a = 255 });
                    rl.drawCircle(h.x - 5, h.y - 16, 2, .black);
                    rl.drawCircle(h.x + 5, h.y - 16, 2, .black);
                    rl.drawCircle(h.x, h.y - 10, 4, .orange);
                }
                context.text(h.lbl, h.x - 18, h.y + 22, 11, .gold);
            }
            const t_w: i32 = @intCast(@divTrunc(@as(u32, session.mole_remaining_ticks) * 480, 360));
            rl.drawRectangle(sx + 32, sy + 224, 480, 10, .dark_gray);
            rl.drawRectangle(sx + 32, sy + 224, t_w, 10, .gold);
        },
        .rope_climb => {
            // Twin climbing ropes + golden summit bell + climbers
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 26, .g = 46, .b = 84, .a = 255 }, .{ .r = 44, .g = 34, .b = 28, .a = 255 });
            rl.drawRectangle(sx + 130, sy + 18, 284, 14, .{ .r = 128, .g = 96, .b = 48, .a = 255 });
            rl.drawCircle(sx + 272, sy + 24, 10, .gold);
            const rx_hero = sx + 196;
            const rx_rival = sx + 348;
            rl.drawRectangle(rx_hero - 2, sy + 32, 5, 196, .{ .r = 196, .g = 166, .b = 108, .a = 255 });
            rl.drawRectangle(rx_rival - 2, sy + 32, 5, 196, .{ .r = 196, .g = 166, .b = 108, .a = 255 });
            const hy = sy + 216 - @divTrunc(@as(i32, @min(session.climb_height, 100)) * 176, 100);
            const ry = sy + 216 - @divTrunc(@as(i32, @min(session.rival_height, 100)) * 176, 100);
            rl.drawCircle(rx_hero, hy, 12, .sky_blue);
            context.text("YOU", rx_hero - 14, hy - 26, 11, .gold);
            rl.drawCircle(rx_rival, ry, 12, .orange);
            context.text("RIVAL", rx_rival - 18, ry - 26, 11, .orange);
        },
        .chinchirorin => {
            // Wooden dice bowl + 3 player dice vs 3 banker dice
            rl.drawEllipse(sx + 272, sy + 124, 170, 88, .{ .r = 96, .g = 58, .b = 30, .a = 255 });
            rl.drawEllipseLines(sx + 272, sy + 124, 170, 88, .gold);
            context.numberText("Wager: {d} potch", .{session.dice_wager}, sx + 20, sy + 14, 15, .gold);
            for (0..3) |di| {
                const px = sx + 178 + @as(i32, @intCast(di)) * 72;
                rl.drawRectangle(px, sy + 72, 44, 44, .ray_white);
                rl.drawRectangleLines(px, sy + 72, 44, 44, .black);
                context.numberText("{d}", .{session.dice_player[di]}, px + 16, sy + 84, 20, .black);

                rl.drawRectangle(px, sy + 136, 44, 44, .{ .r = 240, .g = 212, .b = 176, .a = 255 });
                rl.drawRectangleLines(px, sy + 136, 44, 44, .black);
                context.numberText("{d}", .{session.dice_banker[di]}, px + 16, sy + 148, 20, .red);
            }
            context.text("YOU", sx + 122, sy + 88, 13, .sky_blue);
            context.text("TAI HO", sx + 112, sy + 150, 13, .orange);
        },
        .trading_post => {
            context.numberText("Regional Market   Net Profit: {d} potch", .{session.trade_profit}, sx + 16, sy + 12, 15, .gold);
            for (mg.trade_goods, 0..) |g, gi| {
                const ry = sy + 42 + @as(i32, @intCast(gi)) * 24;
                const sel = (session.cursor % mg.trade_goods.len) == gi;
                if (sel) rl.drawRectangle(sx + 10, ry - 2, sw - 20, 20, .{ .r = 46, .g = 68, .b = 116, .a = 200 });
                const price = session.trade_prices[gi];
                const col: rl.Color = if (price < g.base_price) .green else if (price > (g.base_price * 125) / 100) .gold else .ray_white;
                context.numberText("{s}{s}", .{ if (sel) "> " else "  ", g.name }, sx + 16, ry, 13, if (sel) .gold else .ray_white);
                context.numberText("{d} potch (base {d})", .{ price, g.base_price }, sx + 210, ry, 13, col);
                context.numberText("Held: {d}", .{session.trade_owned[gi]}, sx + 448, ry, 13, .sky_blue);
            }
        },
        .richmond_detective => {
            context.text("Richmond's Confidential Star Dossiers", sx + 16, sy + 12, 15, .gold);
            for (mg.richmond_cases, 0..) |c, ci| {
                const ry = sy + 44 + @as(i32, @intCast(ci)) * 28;
                const sel = (session.cursor % mg.richmond_cases.len) == ci;
                if (sel) rl.drawRectangle(sx + 10, ry - 2, sw - 20, 24, .{ .r = 46, .g = 68, .b = 116, .a = 200 });
                context.numberText("{s}{s}   ({d} potch)", .{ if (sel) "> " else "  ", c.star_name, c.cost }, sx + 16, ry + 2, 14, if (sel) .gold else .ray_white);
            }
        },
    }

    context.panel(48, 336, 544, 60);
    context.text(session.statusText(), 60, 350, 14, .ray_white);
    const hint: []const u8 = switch (session.phase) {
        .intro => "Confirm: Start   Cancel: Leave",
        .active => "Arrows/WASD + Confirm: Play   Cancel: Quit",
        .result => "Confirm / Cancel: Return to field",
    };
    context.text(hint, 60, 412, 14, .light_gray);
}

fn drawS2NamingOverlay(context: *const ui.Context, prompt: journey.S2NamingPrompt) void {
    context.panel(118, 128, 404, 172);
    context.text(prompt.promptTitle(), 146, 152, 22, .gold);
    context.panel(146, 194, 348, 40);
    context.numberText("{s}_", .{prompt.slice()}, 162, 204, 20, .ray_white);
    context.text("Type Name    Confirm: Accept    Cancel: Return", 146, 256, 15, .gold);
}

fn drawS2TeleportOverlay(context: *const ui.Context, menu: journey.S2TeleportMenu) void {
    const items = menu.items();
    const rows_per_page: usize = 9;
    const page: usize = menu.cursor / rows_per_page;
    const start: usize = page * rows_per_page;
    const end: usize = @min(start + rows_per_page, items.len);
    context.panel(98, 42, 444, 376);
    context.text("Viki Teleport", 126, 58, 23, .gold);
    if (items.len == 0) context.text("No destinations are available yet.", 126, 104, 17, .ray_white);
    for (items[start..end], start..) |dest, idx| {
        const row = idx - start;
        context.numberText("{s}{s}", .{ if (idx == menu.cursor) "> " else "  ", dest.label }, 126, 104 + @as(i32, @intCast(row)) * 28, 18, .ray_white);
    }
    context.text("Confirm: Warp    Cancel: Return", 126, 379, 16, .gold);
}

fn drawPartySelectionScene(context: *const ui.Context, state: *const journey.State, active: anytype, res: *resources_mod.Resources) !void {
    res.party_background.?.draw(active.menu.fade);
    var projection: journey.party_selection.View = .{};
    const roster_view = try projection.read(state);
    const hero_name = for (state.combat.progress.party.items()) |member| {
        if (std.mem.eql(u8, member.id, "hero")) break member.name;
    } else return error.MissingSelectorName;
    var details: ?journey.party_selection.selector.Details = null;
    var portrait: ?field.Rect = null;
    if (active.windows.window(.details)) |window| if (window.phase == .open) {
        var buffer: [journey.party_selection.selector.max_roster][]const u8 = undefined;
        const candidates = active.menu.list(roster_view, &buffer);
        if (candidates.len != 0) {
            if (active.menu.cursor >= candidates.len) return error.StaleSelectorRoster;
            details = try journey.party_selection.inspect(state, candidates[active.menu.cursor]);
            if (journey.party_selector_view.portraitVisible(active.menu, roster_view)) {
                portrait = try journey.party_selector_view.portraitRect(state.room_battles.?.bindings, candidates[active.menu.cursor], active.menu.action);
            }
        }
    };
    try journey.party_selector_view.compose(active.menu, active.windows, roster_view, .{ .characters = state.party_catalog.?.characters, .hero = hero_name, .profiles = state.combat.content.party, .details = details, .portrait = portrait }, context.source.?.font.*, res.scripted_dialogue.?);
    drawDialogue(res.scripted_dialogue.?, res.atlas, res.field_font, 2, 0);
}

fn drawCrossingScene(boot_state: *const boot.Boot, res: *resources_mod.Resources, motion: world.State) !void {
    var list: world_view.List = .{};
    try world_view.compose(boot_state.bundle.crossing_art.?.*, motion, res.crossing_view.?, &list);
    for (list.sprites[0..list.length]) |sprite| {
        const rect = sprite.rect;
        rl.drawTexturePro(res.crossing_atlas.?, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{
            .x = @floatFromInt(sprite.x * 2),
            .y = @floatFromInt(sprite.y * 2),
            .width = @floatFromInt(rect.w * 2),
            .height = @floatFromInt(rect.h * 2),
        }, .{ .x = 0, .y = 0 }, 0, .white);
    }
}

fn drawDuelScene(self: *Presentation, context: *const ui.Context, boot_state: *const boot.Boot, state: *const journey.State, res: *resources_mod.Resources) void {
    const active = &(state.active_duel orelse return);
    const left_name = active.state.fighterName(0);
    const right_name = active.state.fighterName(1);
    context.window(12, 6, 616, 38);
    context.numberText("{s} vs {s}   Round {d}", .{
        left_name,
        right_name,
        active.state.round,
    }, 24, 16, 16, .gold);
    const duel_scene = if (res.duel_atlas != null and boot_state.bundle.duel_art != null)
        boot_state.bundle.duel_art.?.scene(active.state.duel.id)
    else
        null;
    if (duel_scene) |scene| {
        drawDuelStage(context, scene, res.duel_atlas.?, active.state, state.elapsed_ticks);
    } else if (active.state.s2_program != null) {
        if (res.s2_duel_sprites) |sheet| {
            // Dramatic sky + ground duel arena with real decoded CDROM/260_IKKI/IDAT_*.BIN fighter sprites.
            context.window(12, 48, 616, 154);
            rl.drawRectangleGradientV(16, 52, 608, 102, .{ .r = 28, .g = 44, .b = 84, .a = 255 }, .{ .r = 126, .g = 86, .b = 62, .a = 255 });
            rl.drawRectangle(16, 154, 608, 44, .{ .r = 56, .g = 50, .b = 44, .a = 255 });
            rl.drawLine(16, 154, 624, 154, .{ .r = 204, .g = 172, .b = 110, .a = 200 });

            const duel_col: usize = @as(usize, active.state.s2_program.?.selector) % 7;
            const cell_w: f32 = 96;
            const cell_h: f32 = 112;
            const lunge: f32 = if (active.state.current_exchange != null) 34.0 else 0.0;
            const bob: f32 = @as(f32, @floatFromInt(@as(i32, @intCast((state.elapsed_ticks / 16) % 2)))) * 2.0;

            const left_src = rl.Rectangle{ .x = @as(f32, @floatFromInt(duel_col)) * cell_w, .y = 0, .width = cell_w, .height = cell_h };
            const right_src = rl.Rectangle{ .x = @as(f32, @floatFromInt(duel_col)) * cell_w, .y = cell_h, .width = -cell_w, .height = cell_h };
            rl.drawTexturePro(sheet, left_src, .{ .x = 132 + lunge, .y = 76 + bob, .width = 108, .height = 120 }, .{ .x = 0, .y = 0 }, 0, .white);
            rl.drawTexturePro(sheet, right_src, .{ .x = 400 - lunge, .y = 76 - bob, .width = 108, .height = 120 }, .{ .x = 0, .y = 0 }, 0, .white);

            // Fighter HP gauges
            for (0..2) |side| {
                const f = active.state.fighters[side];
                const gx: i32 = if (side == 0) 26 else 414;
                const nm = if (side == 0) left_name else right_name;
                context.text(nm, gx, 58, 14, if (side == 0) .gold else .ray_white);
                const max_hp = @max(f.maximum_hp, 1);
                const fill: i32 = @intCast(@divTrunc(@max(f.hp, 0) * 196, max_hp));
                rl.drawRectangle(gx, 76, 196, 10, .dark_gray);
                rl.drawRectangle(gx, 76, fill, 10, if (side == 0) .sky_blue else .orange);
                context.numberText("{d}/{d}", .{ @max(f.hp, 0), f.maximum_hp }, gx, 90, 12, .light_gray);
            }
        } else {
            if (!self.cached_duel_valid) {
                self.cached_duel_left = findS2PortraitRect(state, left_name, true);
                self.cached_duel_right = findS2PortraitRect(state, right_name, false);
                self.cached_duel_valid = true;
            }
            drawDuelFighterCard(context, 12, 48, 304, 154, left_name, active.state.fighters[0], res.atlas, self.cached_duel_left, true);
            drawDuelFighterCard(context, 324, 48, 304, 154, right_name, active.state.fighters[1], res.atlas, self.cached_duel_right, false);
        }
    } else {
        const left_prefix: []const u8 = if (std.mem.eql(u8, active.state.duel.id, "pahn_teo")) "portrait_006_pahn" else "portrait_008_hero";
        const right_prefix: []const u8 = if (std.mem.eql(u8, active.state.duel.id, "shu_kwanda")) "portrait_025_kwanda" else "portrait_110_teo";
        drawDuelFighterCard(context, 12, 48, 304, 154, left_name, active.state.fighters[0], res.atlas, findPortraitRect(state.room_battles, left_prefix), true);
        drawDuelFighterCard(context, 324, 48, 304, 154, right_name, active.state.fighters[1], res.atlas, findPortraitRect(state.room_battles, right_prefix), false);
    }
    context.window(12, 208, 616, 114);
    context.multilineText(context.label(.duel, active.state.cue(), active.state.cue()), 26, 224, 22, 16, .ray_white);
    if (active.state.last_hit) |hit| {
        const victim = if (hit.target == .player) left_name else right_name;
        context.numberText("{s} took {d} damage!", .{ victim, hit.damage }, 26, 274, 14, if (hit.target == .player) .orange else .sky_blue);
    }
    if (active.state.s2Objective()) |obj| {
        context.text(obj, 26, 296, 13, .gold);
    }
    context.window(12, 328, 616, 140);
    const labels = [_][]const u8{ "Attack", "Defend", "Desperate Attack" };
    for (labels, 0..) |label, idx| {
        const selected = @backingInt(active.state.selected) == idx;
        const row_y = 344 + @as(i32, @intCast(idx)) * 28;
        if (selected) context.selection(22, row_y - 4, 250, 24);
        context.numberText("{s}{s}", .{ if (selected) "> " else "  ", context.label(.duel, label, label) }, 30, row_y, 16, if (selected) .gold else .ray_white);
    }
    if (active.state.phase == .finished) {
        const won = (active.state.outcome orelse .defeat) == .victory;
        context.panel(300, 356, 312, 64);
        context.text(if (won) "Duel won!\nPress Z or Enter to continue." else "Duel lost!\nPress Z or Enter to continue.", 316, 372, 15, .gold);
    }
}

fn drawS2WarScene(context: *const ui.Context, session: *const journey.war.s2.Session) void {
    context.window(12, 6, 616, 38);
    const phase_tag: []const u8 = switch (session.phase) {
        .command => "Orders",
        .unit_select => "Select Unit",
        .unit_move => "Move Unit",
        .unit_action => "Unit Action",
        .result => "Result",
    };
    context.numberText("S2 Tactical War #{d}  Turn {d}  [{s}]  Allies {d} vs Enemies {d}", .{
        session.selector,
        session.turn,
        phase_tag,
        session.activeCount(0),
        session.activeCount(1),
    }, 22, 16, 14, .gold);

    context.window(12, 48, 616, 224);
    for (0..journey.war.s2.Session.grid_h) |gy| {
        for (0..journey.war.s2.Session.grid_w) |gx| {
            const tx = 30 + @as(i32, @intCast(gx)) * 38;
            const ty = 58 + @as(i32, @intCast(gy)) * 17;
            const ter = session.terrainAt(@intCast(gx), @intCast(gy));
            const base_col: rl.Color = switch (ter) {
                .plains => if (((gx + gy) & 1) == 0) .{ .r = 46, .g = 86, .b = 52, .a = 255 } else .{ .r = 52, .g = 92, .b = 58, .a = 255 },
                .forest => .{ .r = 22, .g = 62, .b = 34, .a = 255 },
                .hill => .{ .r = 112, .g = 92, .b = 56, .a = 255 },
                .fortress => .{ .r = 92, .g = 96, .b = 110, .a = 255 },
                .river => .{ .r = 32, .g = 76, .b = 138, .a = 255 },
                .bridge => .{ .r = 128, .g = 92, .b = 54, .a = 255 },
            };
            rl.drawRectangle(tx, ty, 37, 16, base_col);
            if (ter == .forest) {
                rl.drawCircle(tx + 10, ty + 8, 4, .{ .r = 14, .g = 46, .b = 22, .a = 255 });
                rl.drawCircle(tx + 26, ty + 7, 4, .{ .r = 16, .g = 50, .b = 24, .a = 255 });
            } else if (ter == .fortress) {
                rl.drawRectangleLines(tx + 3, ty + 2, 31, 12, .{ .r = 190, .g = 196, .b = 210, .a = 220 });
            }
            if (session.phase == .unit_move) {
                if (session.selected_unit) |sel_idx| {
                    if (session.canReachTile(sel_idx, @intCast(gx), @intCast(gy))) {
                        rl.drawRectangle(tx + 1, ty + 1, 35, 14, .{ .r = 65, .g = 175, .b = 255, .a = 105 });
                    }
                }
            }
            rl.drawRectangleLines(tx, ty, 37, 16, .{ .r = 40, .g = 68, .b = 48, .a = 190 });
        }
    }

    for (0..2) |side| {
        for (session.units[side], 0..) |u, idx| {
            if (!u.active) continue;
            const px = 31 + @min(@as(i32, 14), @as(i32, u.x)) * 38;
            const py = 59 + @min(@as(i32, 11), @as(i32, u.y)) * 17;
            const fill: rl.Color = if (side == 0)
                (if (u.acted) .{ .r = 46, .g = 68, .b = 110, .a = 255 } else .{ .r = 45, .g = 114, .b = 220, .a = 255 })
            else
                .{ .r = 195, .g = 55, .b = 55, .a = 255 };
            rl.drawRectangle(px, py, 35, 14, fill);
            const is_selected = side == 0 and session.selected_unit != null and session.selected_unit.? == idx;
            rl.drawRectangleLines(px, py, 35, 14, if (is_selected or idx == 0) .gold else .light_gray);
            const raw_name = u.name();
            const short_name = raw_name[0..@min(raw_name.len, 4)];
            context.numberText("{s}", .{short_name}, px + 2, py + 1, 9, .ray_white);
            const max_hp = @max(@as(i16, 1), u.max_hp);
            const bar_w: i32 = @intCast(@divTrunc(@max(@as(i32, 0), @as(i32, u.hp)) * 33, @as(i32, max_hp)));
            rl.drawRectangle(px + 1, py + 11, 33, 2, .dark_gray);
            rl.drawRectangle(px + 1, py + 11, bar_w, 2, if (side == 0) .sky_blue else .orange);
        }
    }

    // Golden tactical cursor reticle during grid selection/movement.
    if (session.phase == .unit_select or session.phase == .unit_move or session.phase == .unit_action) {
        const cx = 30 + @as(i32, session.cursor_x) * 38;
        const cy = 58 + @as(i32, session.cursor_y) * 17;
        rl.drawRectangleLines(cx - 1, cy - 1, 39, 18, .gold);
        rl.drawRectangleLines(cx, cy, 37, 16, .ray_white);
    }

    context.window(12, 278, 616, 52);
    context.text(session.summary(), 24, 296, 14, .ray_white);

    context.window(12, 336, 616, 132);
    if (session.phase == .unit_action) {
        const sel_u = if (session.selected_unit) |si| session.units[0][si] else journey.war.s2.Session.Unit{};
        const act_cmds = [_][]const u8{ "Attack", sel_u.skill.label(), "Hold (+3 DEF)", "End Phase" };
        for (act_cmds, 0..) |label, idx| {
            const selected = session.unit_action_index == idx;
            const row_y = 348 + @as(i32, @intCast(idx)) * 28;
            if (selected) context.selection(22, row_y - 4, 210, 24);
            context.numberText("{s}{s}", .{ if (selected) "> " else "  ", label }, 30, row_y, 15, if (selected) .gold else .ray_white);
        }
    } else {
        const cmds = [_][]const u8{ "Advance Army", "Tactical Grid", "War Skill Surge", "Retreat" };
        for (cmds, 0..) |label, idx| {
            const selected = session.phase == .command and session.command_index == idx;
            const row_y = 348 + @as(i32, @intCast(idx)) * 28;
            if (selected) context.selection(22, row_y - 4, 210, 24);
            context.numberText("{s}{s}", .{ if (selected) "> " else "  ", label }, 30, row_y, 15, if (selected) .gold else .ray_white);
        }
    }

    if (session.phase == .result) {
        const won = session.outcome == .side0_victory;
        context.panel(290, 364, 320, 64);
        context.text(if (won) "War Battle Victory!\nPress Z or Enter to continue." else "War Battle Defeat.\nPress Z or Enter to continue.", 306, 380, 15, .gold);
    } else {
        context.panel(244, 344, 372, 116);
        const hovered_ter = session.terrainAt(session.cursor_x, session.cursor_y);
        context.numberText("Tile ({d},{d}): {s}", .{ session.cursor_x, session.cursor_y, hovered_ter.label() }, 254, 350, 12, .gold);
        if (session.unitAt(0, session.cursor_x, session.cursor_y)) |ai| {
            const u = session.units[0][ai];
            context.numberText("Allied {s} [{s}] HP {d}/{d} ATK {d} DEF {d}", .{ u.name(), u.unit_class.shortTag(), u.hp, u.max_hp, u.attack, u.defense }, 254, 372, 12, .sky_blue);
            context.numberText("Skill: {s} ({d} left)  MV:{d} RNG:{d}", .{ u.skill.label(), u.skill_uses, u.unit_class.moveRange(), u.unit_class.attackRange() }, 254, 392, 12, .ray_white);
        } else if (session.unitAt(1, session.cursor_x, session.cursor_y)) |ei| {
            const u = session.units[1][ei];
            context.numberText("Enemy {s} [{s}] HP {d}/{d} ATK {d} DEF {d}", .{ u.name(), u.unit_class.shortTag(), u.hp, u.max_hp, u.attack, u.defense }, 254, 372, 12, .orange);
            context.numberText("MV:{d} RNG:{d}  Skill: {s}", .{ u.unit_class.moveRange(), u.unit_class.attackRange(), u.skill.label() }, 254, 392, 12, .ray_white);
        } else {
            context.text("Left/Right: Grid   Z/Enter: Command   X: Back", 254, 374, 12, .light_gray);
            var a_row: usize = 0;
            for (session.units[0]) |u| {
                if (!u.active or a_row >= 3) continue;
                const ry: i32 = 396 + @as(i32, @intCast(a_row)) * 18;
                context.numberText("{s}[{s}] {d}/{d}", .{ u.name()[0..@min(u.name().len, 7)], u.unit_class.shortTag(), u.hp, u.max_hp }, 254, ry, 11, .sky_blue);
                a_row += 1;
            }
            var e_row: usize = 0;
            for (session.units[1]) |u| {
                if (!u.active or e_row >= 3) continue;
                const ry: i32 = 396 + @as(i32, @intCast(e_row)) * 18;
                context.numberText("{s}[{s}] {d}/{d}", .{ u.name()[0..@min(u.name().len, 7)], u.unit_class.shortTag(), u.hp, u.max_hp }, 440, ry, 11, .orange);
                e_row += 1;
            }
        }
    }
}

fn drawEndingScene(context: *const ui.Context, state: *const journey.State, res: *resources_mod.Resources) void {
    const active = &(state.active_ending orelse return);
    const asset = active.parsed.value;
    const total_phases = asset.bounded_ending.main_ending_phases;

    // Starlit twilight backdrop across the full 640x480 stage.
    rl.drawRectangleGradientV(0, 0, 640, 480, .{ .r = 10, .g = 16, .b = 38, .a = 255 }, .{ .r = 42, .g = 24, .b = 54, .a = 255 });
    for (0..36) |si| {
        const sx: i32 = @intCast((si * 97 + 19) % 624 + 8);
        const sy: i32 = @intCast((si * 53 + 11) % 440 + 16);
        const twinkle: u8 = if (((state.elapsed_ticks / 12) + si) % 3 == 0) 245 else 130;
        rl.drawCircle(sx, sy, if ((si % 5) == 0) 2 else 1, .{ .r = 255, .g = 238, .b = 186, .a = twinkle });
    }

    context.window(12, 10, 616, 72);
    const title_str: []const u8 = if (state.data.isSuikoden2()) "Suikoden II - 108 Stars Epilogue" else "Suikoden - 108 Stars Epilogue";
    context.numberText("{s} ({s})", .{ title_str, if (active.phase_index < total_phases) "Finale" else "Epilogue Roll" }, 26, 20, 18, .gold);
    const alive_count = active.census.recruited + active.census.recruited_alternate;
    const lost_count = active.census.lost + active.census.lost_alternate;
    context.numberText("Stars Gathered: {d}/108   Fallen: {d}   Unrecruited: {d}", .{ alive_count, lost_count, active.census.absent }, 26, 46, 13, .sky_blue);
    // 108-Star Destiny progress gauge
    const gauge_w: i32 = @intCast(@min(@as(usize, 180), (alive_count * 180) / 108));
    rl.drawRectangle(430, 48, 180, 10, .dark_gray);
    rl.drawRectangle(430, 48, gauge_w, 10, if (alive_count >= 108) .gold else .sky_blue);

    if (active.phase_index < total_phases) {
        context.window(24, 94, 592, 304);
        context.numberText("Finale Scene {d} of {d}", .{ active.phase_index + 1, total_phases }, 44, 112, 17, .gold);
        context.multilineText(asset.bounded_ending.text, 44, 152, 24, 16, .ray_white);
        context.text("Thank you for playing OpenSuiko.", 44, 344, 15, .sky_blue);
        context.text("Press Z / Enter to advance to the 108 Stars Epilogue.", 44, 418, 15, .gold);
    } else {
        context.window(24, 94, 592, 312);
        const start: usize = active.entry_cursor;
        const end = @min(start + 4, asset.entries.len);
        for (asset.entries[start..end], 0..) |entry, row| {
            const result = endings.plan(asset, start + row, &active.recruit_flags) catch null;
            const status_label: []const u8 = if (result) |r| switch (r.variant) {
                .recruited => "Joined the Liberation",
                .recruited_alternate => "Joined (Special Fate)",
                .lost => "Fallen in Battle",
                .lost_alternate => "Fallen (Special Fate)",
                .absent => "Never Met",
            } else "Unknown";
            const badge_col: rl.Color = if (result) |r| switch (r.variant) {
                .recruited, .recruited_alternate => .gold,
                .lost, .lost_alternate => .orange,
                .absent => .light_gray,
            } else .light_gray;

            const card_y: i32 = 104 + @as(i32, @intCast(row)) * 72;
            rl.drawRectangle(36, card_y, 568, 64, .{ .r = 18, .g = 26, .b = 48, .a = 220 });
            rl.drawRectangleLines(36, card_y, 568, 64, .{ .r = 132, .g = 112, .b = 68, .a = 200 });

            // Portrait frame sampled from the package atlas when available
            const p_rect: ?field.Rect = if (state.data.isSuikoden2())
                findS2PortraitRect(state, entry.display_name, entry.character_id == 1)
            else
                findPortraitRect(state.room_battles, entry.member_id);
            rl.drawRectangle(44, card_y + 4, 56, 56, .{ .r = 10, .g = 14, .b = 26, .a = 255 });
            if (p_rect) |rect| {
                rl.drawTexturePro(res.atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{ .x = 44, .y = @floatFromInt(card_y + 4), .width = 56, .height = 56 }, .{ .x = 0, .y = 0 }, 0, .white);
            } else {
                context.numberText("#{d}", .{start + row + 1}, 56, card_y + 22, 16, badge_col);
            }
            rl.drawRectangleLines(44, card_y + 4, 56, 56, badge_col);

            context.numberText("Star #{d}: {s}", .{ start + row + 1, entry.display_name }, 114, card_y + 12, 17, .ray_white);
            context.text(status_label, 114, card_y + 38, 14, badge_col);
        }
        context.text("Up/Down: Browse 108 Stars Epilogue   |   Z/Enter: Finish & Unlock Gallery", 28, 422, 14, .gold);
    }
}

fn drawBattleScene(context: *const ui.Context, state: *const journey.State, res: *resources_mod.Resources) void {
    battle_view.draw(context, state.combat, res.actors, res.floor, res.battle_ground, res.effect_atlas, &res.dynamic_effect);
    if (state.mode == .defeat and !state.combat.hasDepartureFlights()) {
        context.panel(72, 76, 496, 210);
        context.text("Party defeated", 94, 96, 26, .gold);
        if (state.defeatContinuesScene()) {
            context.text("Enter: continue", 94, 150, 20, .ray_white);
        } else if (state.defeatEndsRun()) {
            context.text("Enter: return to title", 94, 150, 20, .ray_white);
        } else {
            context.text("Enter: retry from before this encounter", 94, 150, 20, .ray_white);
            context.text("The retry restores all pre-battle party state.", 94, 195, 17, .light_gray);
            context.text("Close the window to leave without saving.", 94, 245, 17, .light_gray);
        }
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
        .dice => try drawDiceScene(context, boot_state, state, state.dice_game.?, res),
        .side_game => side_game_view.draw(context, state),
        .s2_minigame => if (state.s2_minigame) |*session| drawS2MinigameOverlay(context, session),
        .s2_naming => if (state.s2_naming) |prompt| drawS2NamingOverlay(context, prompt),
        .teleport => {
            if (state.s2_teleport) |menu| {
                drawS2TeleportOverlay(context, menu);
            } else if (state.teleport_session) |session| {
                drawTeleportOverlay(context, session);
            }
        },
        .party_selection => try drawPartySelectionScene(context, state, state.party_selection.?, res),
        .crossing => |motion| try drawCrossingScene(boot_state, res, motion),
        .field => {
            rl.drawTextureRec(res.field_canvas.texture, .{ .x = 0, .y = 0, .width = 512, .height = -432 }, .{ .x = 64, .y = 0 }, .white);
            if (state.episodeObjective()) |guide| {
                context.panel(6, 440, 628, 34);
                context.text(guide, 14, 450, 13, .gold);
            }
        },
        .duel => drawDuelScene(self, context, boot_state, state, res),
        .war => {
            if (state.s2_active_war) |*s2_war| {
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
        .battle => drawBattleScene(context, state, res),
    }
}

fn drawBattleWipe(field_texture: rl.Texture2D, radius: i32) void {
    const gl = rl.gl;
    gl.rlDisableBackfaceCulling();
    defer {
        gl.rlDrawRenderBatchActive();
        gl.rlEnableBackfaceCulling();
    }
    gl.rlSetTexture(field_texture.id);
    gl.rlBegin(4);
    gl.rlColor4ub(255, 255, 255, 255);
    var right = battle_entrance.spoke(battle_entrance.sector_count, radius);
    for (0..battle_entrance.sector_count) |offset| {
        const left = battle_entrance.spoke(battle_entrance.sector_count - 1 - offset, radius);
        const vertices = [4]battle_entrance.Point{ left.edge, right.edge, left.inner, right.inner };
        const texels = [4]battle_entrance.Point{ left.edge, right.edge, battle_entrance.center, battle_entrance.center };
        for ([_]usize{ 0, 1, 2, 1, 3, 2 }) |corner| {
            const texel = texels[corner];
            const vertex = vertices[corner];
            // The field render texture stores its first screen row at the top of the V range.
            gl.rlTexCoord2f(@as(f32, @floatFromInt(texel.x)) / 320, 1 - @as(f32, @floatFromInt(texel.y)) / 240);
            gl.rlVertex2f(@floatFromInt(2 * vertex.x), @floatFromInt(2 * vertex.y));
        }
        right = left;
    }
    gl.rlEnd();
    gl.rlSetTexture(0);
}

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
