//! Original resident 8EAE4 transfer request. Source page is the current
//! draw selector (+E0), not the scanout or a frame-number parity guess.
//! No published resident framebuffer exists on the default Journey path.
const std = @import("std");
pub const Move = struct { sx: u16, sy: u16, dx: u16, dy: u16, w: u16, h: u16 };
pub fn moves(draw_page: u1) [2]Move {
    const y = 240 * @as(u16, draw_page);
    return .{
        .{ .sx = 0, .sy = y, .dx = 576, .dy = 256, .w = 192, .h = 240 },
        .{ .sx = 192, .sy = y, .dx = 768, .dy = 256, .w = 128, .h = 240 },
    };
}
pub const Request = struct {
    attempt: *const anyopaque,
    handoff: *const anyopaque,
    visit: u64,
    generation: u64,
    callback: u32,
    previous_submission: u32,

    /// A renderer owning a *real* resident page must supply both its own
    /// current selector and its previously completed submission. Drawing an
    /// unrelated battle image or fabricating an elapsed frame never qualifies.
    pub fn select(q: Request, renderer: anytype, submitted: anytype, active_page: ?u1) ![2]Move {
        const e = try renderer.observe(submitted);
        if (e.source != .s2_resident or e.owner != q.attempt or e.visit != q.visit or e.generation != q.generation or
            e.simulation_frame != q.previous_submission or e.width != 320 or e.height != 240 or
            q.callback == 0 or q.previous_submission != q.callback - 1)
            return error.UnboundS2ResidentFrame;
        const page = active_page orelse return error.UnboundS2DrawSelector;
        if (e.page != page) return error.StaleS2DrawPage;
        return moves(page);
    }
};
