//! Historical audience scene renderer; the live game uses field_presentation.
const std = @import("std");
const opening = @import("opening.zig");
const presentation = @import("field_presentation");
pub const List = presentation.List;
pub const Line = presentation.Line;
pub const Piece = presentation.Piece;
const Ordered = struct { depth: i32, order: usize, piece: presentation.Sprite };
fn less(_: void, a: Ordered, b: Ordered) bool {
    return if (a.depth == b.depth) a.order < b.order else a.depth < b.depth;
}

pub fn compose(live: *const opening.Live, scene: opening.art.Scene, list: *List) !void {
    list.length = 0;
    list.appearance = .{};
    const room = scene.roomById(live.seed.room) orelse return error.UnknownOpeningRoom;
    var ordered: [4163]Ordered = undefined;
    var length: usize = 0;
    const camera = live.stage.camera;
    for (room.draws, 0..) |draw, i| {
        const sampled = draw.sample(live.elapsed);
        ordered[length] = .{ .depth = draw.depth, .order = i, .piece = .{ .rect = sampled.rect, .x = sampled.x - camera.x, .y = sampled.y - camera.y, .width = sampled.rect.w, .height = sampled.rect.h } };
        length += 1;
    }
    for (0..live.stage.actor_count + @as(usize, @intFromBool(live.stage.follower != null))) |i| {
        const actor = if (i == live.stage.actor_count) live.stage.follower.?.actor else live.stage.actors[i];
        if (!actor.attached or actor.released) continue;
        const pose = actor.drawPose();
        if (!pose.visible) continue;
        const frames = if (std.mem.eql(u8, actor.graphic, "hero")) scene.player_clips[pose.variant].frames else scene.character(actor.graphic).?.clips[pose.variant].frames;
        if (pose.frame >= frames.len) return error.InvalidOpeningAnimationFrame;
        const frame = frames[pose.frame];
        ordered[length] = .{ .depth = if (actor.support) |support| support.depth else @divTrunc(actor.motion.y, 8), .order = room.draws.len + i, .piece = .{ .rect = frame.rect, .x = pose.x - frame.anchor_x - camera.x, .y = pose.y - frame.anchor_y - camera.y, .width = frame.rect.w, .height = frame.rect.h } };
        length += 1;
    }
    std.mem.sort(Ordered, ordered[0..length], {}, less);
    for (ordered[0..length]) |item| try list.add(item.piece.rect, item.piece.x, item.piece.y, item.piece.width, item.piece.height, false);
    for (live.stage.boxes, 0..) |box, slot| {
        const selected: ?u1 = if (slot == 1 and live.stage.choice_open and live.stage.selection != null and !live.stage.selection.?.outline_only) live.stage.choice else null;
        try presentation.dialogue(list, scene, box, slot, selected, null, null);
    }
    if (live.stage.choice_open) if (live.stage.selection) |state| try list.selection(state);
}
