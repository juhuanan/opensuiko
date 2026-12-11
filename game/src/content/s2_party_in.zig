//! Strict data projection of the two original PARTYIN worker relocations.
//! A Worker is not a CD completion, a callback receipt, or a party mutation.
const std = @import("std");
const material = @import("s2_program_material.zig");

pub const Window = struct {
    x: i16,
    y: i16,
    initial_cols: u8,
    cols: u8,
    rows: u8,
    cell_w: u8,
    cell_h: u8,
    open_updates: u8,
};

pub const Worker = struct {
    selector: u8,
    bank: u1,
    lba: u32,
    size: u32,
    source_sha256: [64]u8,
    entry_offset: u32,
    worker_offset: u32,
    work_size: u16,
    window: Window,
    role_text: [11]u8,
    notice_state: u8,
    notice_ticks: u8,
    notice_counter: u8,
    confirm_mask: u8,
    active_slots: u8,
    add_mode: u8,
    accepted_rows: u8, // bounded port subset, not the native row limit
    role: u8,
    commit_state: u8,
    free_slot_request: u8,
    commit_entry: u32,
    release_state: u8,
    release_entry: u32,

    pub fn matches(w: *const Worker, resource: anytype) bool {
        const family = resource.family orelse return false;
        const filename = if (w.bank == 0) "CDROM/130_SHOP/PARTYIN1.BIN" else "CDROM/130_SHOP/PARTYIN2.BIN";
        const base: u32 = if (w.bank == 0) 0x8010dc50 else 0x8015dc50;
        return resource.selector == w.selector and resource.lba == w.lba and resource.size == w.size and
            std.mem.eql(u8, resource.file, filename) and std.mem.eql(u8, &resource.sha256, &w.source_sha256) and
            resource.first_word == base + w.entry_offset and family.bank == w.bank and
            family.constructor == w.entry_offset and family.update == w.worker_offset and family.handle_bytes == w.work_size;
    }
};

pub const Intent = struct { worker: Worker, cid: u8 };
pub const Packet = struct {
    workers: [2]Worker,

    pub fn validate(p: *const Packet, resources: anytype) !void {
        for (&p.workers, 0..) |w, bank| {
            if (!std.meta.eql(w, canonical.workers[bank]) or resources.len <= w.selector or !w.matches(resources[w.selector]))
                return error.UnboundS2PartyWorkerSource;
        }
    }

    /// Select only the source-proven single-row active addition. This binds
    /// resources and original args, not current host/CD/map/audio readiness.
    pub fn forProgram(p: *const Packet, call: anytype, resource: anytype, image: anytype, bank: [14]?u8) !Intent {
        const selected = call.bank() catch return error.UnboundS2PartyWorkerCall;
        if (call.mode != 0 or call.phase() != 0x38) return error.UnboundS2PartyWorkerCall;
        const w = &p.workers[selected];
        if (!std.meta.eql(w.*, canonical.workers[selected]) or !w.matches(resource) or
            image.selector != w.selector or image.bank != selected or image.lba != resource.lba or image.size != resource.size or
            image.first_word != resource.first_word or !std.mem.eql(u8, &image.source_sha256, &w.source_sha256) or
            !std.meta.eql(image.setup, source_setup)) return error.UnboundS2PartyWorkerSource;
        const a = image.setup;
        if (bank[a.mode_arg] != w.add_mode or bank[a.count_arg] != w.accepted_rows or bank[a.role_arg] != w.role)
            return error.UnboundS2PartyWorkerArguments;
        const cid = bank[a.cid_arg] orelse return error.UnboundS2PartyWorkerArguments;
        if (cid == 0 or cid >= 85) return error.UnboundS2PartyWorkerArguments;
        return .{ .worker = w.*, .cid = cid };
    }
};

const source_setup: material.Setup = .{
    .args_offset = 0x12ca,
    .mode_arg = 0,
    .count_arg = 1,
    .cid_arg = 2,
    .role_arg = 3,
    .arg_stride = 2,
    .mode_state = 5,
    .count_state = 9,
    .rows_state = 16,
    .role_state = 17,
    .row_stride = 3,
    .row_slots = 8,
    .ids_state = 40,
};

fn retail(bank: u1, lba: u32, digest: [64]u8) Worker {
    return .{
        .selector = 27 + @as(u8, bank),
        .bank = bank,
        .lba = lba,
        .size = 66224,
        .source_sha256 = digest,
        .entry_offset = 0x2c8,
        .worker_offset = 0x12d8,
        .work_size = 172,
        .window = .{ .x = -140, .y = -100, .initial_cols = 17, .cols = 12, .rows = 3, .cell_w = 8, .cell_h = 12, .open_updates = 14 },
        .role_text = "joins party".*,
        .notice_state = 3,
        .notice_ticks = 80,
        .notice_counter = 0x88,
        .confirm_mask = 0x44,
        .active_slots = 6,
        .add_mode = 1,
        .accepted_rows = 1,
        .role = 1,
        .commit_state = 23,
        .free_slot_request = 8,
        .commit_entry = 0x800735c8,
        .release_state = 99,
        .release_entry = 0x34d8,
    };
}

/// US registered region 13 indices 27 and 28, from two separately retained
/// physical extents. A normalized producer must reproduce their exact fields.
pub const canonical: Packet = .{ .workers = .{
    retail(0, 91924, "f7b8b4555f8b0bbfee65570b8df1514acca50a53ace4fc52a6a0d755024c6db2".*),
    retail(1, 91957, "9aec26342860cb95feba500fd9b9a5c928854f81656acf906a15a94eaa8d10b3".*),
} };

test "party addition intent requires exact resource, mapped mode and complete one-row arguments" {
    const t = std.testing;
    const FakeCall = struct {
        mode: u8 = 0,
        buffer: u1 = 1,
        fn bank(c: @This()) !u1 {
            return c.buffer;
        }
        fn phase(c: @This()) u8 {
            return if (c.mode == 1) 0x32 else 0x38;
        }
    };
    const w = canonical.workers[1];
    const Family = struct { bank: u1, constructor: u32, update: u32, handle_bytes: u16 };
    const Resource = struct { family: ?Family, selector: u8, file: []const u8, lba: u32, size: u32, first_word: u32, sha256: [64]u8 };
    const resource: Resource = .{ .family = @as(?Family, .{ .bank = 1, .constructor = w.entry_offset, .update = w.worker_offset, .handle_bytes = w.work_size }), .selector = w.selector, .file = "CDROM/130_SHOP/PARTYIN2.BIN", .lba = w.lba, .size = w.size, .first_word = @as(u32, 0x8015df18), .sha256 = w.source_sha256 };
    var img: material.Image = .{ .selector = w.selector, .bank = 1, .lba = w.lba, .size = w.size, .first_word = resource.first_word, .source_sha256 = w.source_sha256, .setup = source_setup };
    var args: [14]?u8 = @splat(null);
    args[0..4].* = .{ 1, 1, 80, 1 };
    try t.expectEqual(Intent{ .worker = w, .cid = 80 }, try canonical.forProgram(FakeCall{}, resource, img, args));
    try t.expectError(error.UnboundS2PartyWorkerCall, canonical.forProgram(FakeCall{ .mode = 1 }, resource, img, args));
    try t.expectError(error.UnboundS2PartyWorkerSource, canonical.forProgram(FakeCall{ .buffer = 0 }, resource, img, args));
    args[1] = 2;
    try t.expectError(error.UnboundS2PartyWorkerArguments, canonical.forProgram(FakeCall{}, resource, img, args));
    args[1] = 1;
    img.setup.cid_arg = 3;
    try t.expectError(error.UnboundS2PartyWorkerSource, canonical.forProgram(FakeCall{}, resource, img, args));
}
