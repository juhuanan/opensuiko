//! Original Suikoden II tactics deployment rows and first objective branch.
//! These are source seeds, NOT a playable formation or inferred objectives:
//! availability, saved assignments, and scenario commands can change them.
const std = @import("std");
const program = @import("s2_war_completion.zig");
const Words = program.Words;
const base = program.base;
const Unsupported = error.UnverifiedWarUnitProgram;

const model = @import("s2_war_plan");
pub const Row = model.Row;
pub const InitKind = model.InitKind;
pub const ObjectiveEdge = enum { side0_slot0_status2, side1_slot0_status2, auxiliary_returns_negative_one };
pub const Scan = struct { side: u8 = 0, first: u8, exclusive_end: u8, match_status: u8 = 1 };
pub const Objective = struct {
    callback_offset: u32,
    first_test: ObjectiveEdge,
    // When this exact condition is met, the callback writes marker at +56
    // and optionally the signed result byte at +67, then returns -1.
    marker: u8,
    result_byte: ?i8 = null,
    // No fall-through of an unknown helper or of another scenario's rules.
    remaining_native_offset: u32,
    helper_offset: ?u32 = null,
    // These are additional verified source tests, not blanket victory rules.
    manager_word_threshold: ?i16 = null,
    status_one_scan: ?Scan = null,
};
pub const StoryClear = model.StoryClear;
pub const Adjustment = model.Adjustment;
pub const SaveInput = struct { offset: u16, count: u8 };
pub const Command = struct { row: u8, callback_byte: u8, program_offset: u32 };
pub const Commands = struct {
    table_offset: u32,
    row_bytes: u8,
    objective_step: Command,
    switch_enter: Command,
    // Physical unit byte set on every old-side row, cleared on the new side.
    // The code here does not decide that this means "already moved".
    switch_unit_byte: u8,
};
pub const Source = struct {
    init_kind: InitKind,
    deployment_offset: u32,
    rows: [2][15]Row,
    status_read_offset: u32,
    status_write_offset: u32,
    writes_two_case_offset: u32,
    commands: Commands,
    save_assignment_input: ?SaveInput,
    after_rows: [2]?Adjustment,
    objective: Objective,
};

fn eq(actual: u32, expected: u32) !void {
    if (actual != expected) return Unsupported;
}

fn unitAddressMath(r: Words, at: u32) !void {
    // side and slot are unsigned bytes. After these 10 ops v0 is
    // 20*(side*15 + slot), NOT an index into saved party or player IDs.
    try r.matches(at, &.{ 0x30a500ff, 0x00053080, 0x00c53021, 0x308400ff, 0x00041880, 0x00641821, 0x00031100, 0x00431023, 0x00461021, 0x00021080 });
}

fn returnOnly(r: Words, at: u32) !void {
    // The conditional result is already in v0: check that the common exit
    // can only reload callee-saved registers/reset sp before JR RA.
    _ = try r.imm(at, 0x8fbf); // otherwise JR could return into the last local JAL
    var restored_stack = false;
    for (1..12) |i| {
        const p = at + 4 * @as(u32, @intCast(i));
        const w = try r.word(p);
        if (w == 0x03e00008) {
            if (!restored_stack) return Unsupported;
            try r.matches(p + 4, &.{0});
            return;
        }
        if (restored_stack) return Unsupported;
        if (w >> 16 == 0x27bd) {
            const size = w & 0xffff;
            if (size == 0 or size > 512 or size & 7 != 0) return Unsupported;
            restored_stack = true;
            continue;
        }
        const rt = (w >> 16) & 31;
        if (w >> 21 != 0x47d or !(rt == 30 or (rt >= 16 and rt <= 23))) return Unsupported;
    }
    return Unsupported;
}

const Units = struct { read: u32, write: u32, set_two: u32, address: u32 };
fn statusAccess(r: Words) !Units {
    // Native object command reads status, then changes 1 to 5; a separate
    // command table entry invokes the *same* setter with literal status 2.
    const command = try r.indexed(base + 0x138, 0);
    try r.matches(command + 0x58c, &.{ 0x90440001, 0x90450002 });
    const get = try r.target(command + 0x594, 3);
    try r.matches(command + 0x598, &.{ 0, 0x24030001 });
    _ = try r.branch(command + 0x5a0, 0x1443);
    try r.matches(command + 0x5b0, &.{ 0x90440001, 0x90450002 });
    const set = try r.target(command + 0x5b8, 3);
    try r.matches(command + 0x5bc, &.{0x24060005});
    const array = try r.addrPair(get, 0x3c07, get + 4, 0x24e7);
    try unitAddressMath(r, get + 8);
    try r.matches(get + 48, &.{ 0x00471021, 0x90420007, 0x03e00008, 0 });
    try r.matches(set, &.{0x00c04021});
    try eq(try r.addrPair(set + 4, 0x3c07, set + 8, 0x24e7), array);
    try unitAddressMath(r, set + 12);
    // The native setter refuses rows whose live unit byte +2 is signed -1.
    try r.matches(set + 52, &.{ 0x00472021, 0x80830002, 0x2402ffff, 0x10620002, 0, 0xa0880007, 0x03e00008, 0 });
    const case = try r.indexed(base + 0x2dc, 0);
    _ = try r.addrPair(case, 0x3c02, case + 4, 0x8044);
    _ = try r.addrPair(case + 8, 0x3c02, case + 12, 0x8045);
    try eq(try r.target(case + 16, 3), set);
    try r.matches(case + 20, &.{0x24060002});
    return .{ .read = get, .write = set, .set_two = case, .address = array };
}

const Formation = struct { source: u32, kind: InitKind, save_read: ?SaveInput, after: [2]?Adjustment };
fn adjustment(units: u32, address: u32, value: u8, gate: ?StoryClear) !Adjustment {
    if (address < units or address - units >= 2 * 15 * 20) return Unsupported;
    const i = address - units;
    return .{ .side = @intCast(i / 300), .slot = @intCast(i / 20 % 15), .field = @intCast(i % 20), .value = value, .if_story_clear = gate };
}
fn afterRows(r: Words, at: u32, units: u32) ![2]?Adjustment {
    var out: [2]?Adjustment = @splat(null);
    var epilogue = at;
    const first = try r.word(at);
    if (first >> 16 == 0x3c02) {
        if ((try r.word(at + 4)) >> 16 == 0x9042) {
            const flag = try r.addrPair(at, 0x3c02, at + 4, 0x9042);
            const mask = try r.imm(at + 12, 0x3042);
            if (flag < program.story or flag - program.story >= 256 or mask == 0 or mask > 255 or mask & (mask - 1) != 0) return Unsupported;
            try r.matches(at + 8, &.{0});
            try eq(try r.branch(at + 16, 0x1440), at + 28);
            const dest = try r.addrPair(at + 20, 0x3c02, at + 24, 0xa040);
            out[0] = try adjustment(units, dest, 0, .{ .byte = @intCast(flag - program.story), .mask = @intCast(mask) });
            epilogue = at + 28;
        } else {
            try eq(try r.addrPair(at, 0x3c02, at + 4, 0x2442), units);
            try r.matches(at + 8, &.{0x2403ffff});
            for (0..2) |i| {
                const field = try r.imm(at + 12 + 4 * @as(u32, @intCast(i)), 0xa043);
                if (field >= 600) return Unsupported;
                out[i] = try adjustment(units, units + field, 0xff, null);
            }
            epilogue = at + 20;
        }
    }
    try returnOnly(r, epilogue);
    return out;
}
fn formation(r: Words, at: u32, units: u32) !Formation {
    // Called twice in normal setup, with other preparation in between.
    // Each form copies source +0/+1/+2 into one live record's +0/+1/+7.
    var src: u32 = undefined;
    var kind: InitKind = undefined;
    var save_read: ?SaveInput = null;
    const first = try r.word(at);
    if (first == 0x27bdffb0 and (try r.word(at + 4)) >> 16 == 0x3c02) {
        kind = .overlay_rows;
        try eq(try r.addrPair(at + 4, 0x3c02, at + 8, 0x2446), units);
        src = try r.addrPair(at + 12, 0x3c07, at + 16, 0x24e7);
        try eq(try r.addrPair(at + 0x68, 0x3c07, at + 0x6c, 0x24e7), src);
        try r.matches(at + 0x70, &.{ 0x00671821, 0x90620000, 0x02a62021, 0xa0820000, 0x90620001, 0x24140001, 0xa0820001, 0x90650002, 0x24020080, 0xa0820013, 0xa0850007 });
    } else if (first == 0x27bdffb8) {
        kind = .overlay_rows_with_id8_filter;
        src = try r.addrPair(at + 4, 0x3c06, at + 8, 0x24c6);
        try eq(try r.addrPair(at + 0x64, 0x3c06, at + 0x68, 0x24c6), src);
        try eq(try r.addrPair(at + 0x70, 0x3c06, at + 0x74, 0x24c6), units);
        try r.matches(at + 0x78, &.{ 0x90820000, 0x02a61821, 0xa0620000, 0x90820001, 0, 0xa0620001, 0x90850002, 0x24020080, 0xa0620013, 0xa0650007, 0x90820003, 0, 0xa0620002, 0x80830003, 0x24020008 });
        try eq(try r.branch(at + 0xb4, 0x1462), at + 0x170);
        try r.matches(at + 0x160, &.{ 0x02a61821, 0x2402ffff, 0xa0620002, 0xa0600007 });
    } else {
        kind = .overlay_rows_with_save_inputs;
        try r.matches(at, &.{ 0x27bdffb0, 0x3c068006, 0x34c61000 });
        try r.matches(at + 0x34, &.{0xafa60018}); // save base, not the source of the 210-byte table
        src = try r.addrPair(at + 0x54, 0x3c06, at + 0x58, 0x24c6);
        try eq(try r.addrPair(at + 0x70, 0x3c06, at + 0x74, 0x24c6), src);
        try eq(try r.addrPair(at + 0x7c, 0x3c06, at + 0x80, 0x24c6), units);
        try r.matches(at + 0x84, &.{ 0x90430000, 0x02c62021, 0xa0830000, 0x90430001, 0, 0xa0830001, 0x90430002, 0x24020080, 0xa0820013, 0xa0830007 });
        // Assemble a saved assignment address from the actual retained save
        // base, compare its signed byte to this unit's +2, and conditionally
        // write a matching assignment. Not a second saved roster.
        const save_offset = try r.imm(at + 0x41c, 0x3402);
        try r.matches(at + 0x420, &.{ 0x8fa60018, 0, 0x00d31821, 0x00621821 });
        try eq(try r.addrPair(at + 0x430, 0x3c06, at + 0x434, 0x24c6), units);
        try r.matches(at + 0x438, &.{ 0x02c62021, 0x80630000, 0x80820002, 0, 0x14620005, 0x2aa20003, 0x10400003, 0x00951021, 0xa0510002, 0x26b50001, 0x26730001 });
        const count = try r.imm(at + 0x464, 0x2a62);
        if (save_offset != 0x80d8 or count != 28 or try r.branch(at + 0x468, 0x1440) != at + 0x35c) return Unsupported;
        save_read = .{ .offset = save_offset, .count = @intCast(count) };
    }
    // The compiler allocated distinct record arrays, not thirty unbounded
    // records starting at a guessed label. Reject altered loop bounds.
    var loop: ?u32 = null;
    for (0..0x180) |i| {
        const p = at + 4 * @as(u32, @intCast(i));
        const w = try r.word(p);
        if (w == 0x03e00008) break;
        if (w != (if (kind == .overlay_rows_with_save_inputs) @as(u32, 0x28c2000f) else 0x2bc2000f)) continue;
        if (loop != null) return Unsupported;
        loop = p;
    }
    const p = loop orelse return Unsupported;
    if (kind == .overlay_rows_with_save_inputs) {
        const dest_step = try r.word(p - 32);
        const source_step = try r.word(p - 24);
        if (!((dest_step == 0x27de0014 and source_step == 0x26f70007) or
            (dest_step == 0x26f70014 and source_step == 0x27de0007))) return Unsupported;
        try r.matches(p - 20, &.{ 0x24c60007, 0xafa6001c, 0x8fa60014, 0x26d60014, 0x24c60001 });
        try eq(try r.branch(p + 4, 0x1440), at + 0x64);
        try r.matches(p + 8, &.{ 0xafa60014, 0x8fa60020, 0, 0x24c60069, 0xafa60020, 0x8fa60024, 0, 0x24c6012c, 0xafa60024, 0x8fa60010, 0, 0x24c60001, 0x28c20002 });
        try eq(try r.branch(p + 60, 0x1440), at + 0x44);
    } else {
        try r.matches(p - 12, &.{ 0x26f70014, 0x26d60007, 0x27de0001 });
        try eq(try r.branch(p + 4, 0x1440), at + @as(u32, if (kind == .overlay_rows) 0x5c else 0x58));
        try r.matches(p + 8, &.{0x26b50014});
        // Side advances by 15*7 bytes in source and 15*20 in the live pool.
        const add: u32 = if (kind == .overlay_rows) 0x24e70000 else 0x24c60000;
        try eq(try r.word(p + 20), add | 105);
        try eq(try r.word(p + 36), add | 105);
        try eq(try r.word(p + 52), add | 300);
        try eq(try r.word(p + 72), if (kind == .overlay_rows) 0x28e20002 else 0x28c20002);
        try eq(try r.branch(p + 76, 0x1440), at + @as(u32, if (kind == .overlay_rows) 0x4c else 0x44));
    }
    const after = try afterRows(r, p + @as(u32, if (kind == .overlay_rows_with_save_inputs) 68 else 84), units);
    return .{ .source = src, .kind = kind, .save_read = save_read, .after = after };
}

fn statusOneLoop(r: Words, call: u32, getter: u32, exclusive_end: u16) !void {
    try eq(try r.target(call, 3), getter);
    try r.matches(call + 4, &.{0x02002821}); // a1=s0, selected slot
    _ = try r.branch(call + 8, 0x1051);
    try r.matches(call + 12, &.{0x26100001});
    try eq(try r.imm(call + 16, 0x2a02), exclusive_end);
    try eq(try r.branch(call + 20, 0x1440), call);
    try r.matches(call + 24, &.{0x00002021}); // side 0 on every iteration
}

fn objective(r: Words, pc: u32, getter: u32, mgr: u32) !Objective {
    const first = try r.word(pc + 4);
    if (first == 0x00002021) {
        try r.matches(pc + 4, &.{ 0x00002021, 0x00802821 }); // side=slot=0
        const call: u32 = switch (try r.word(pc)) {
            0x27bdffe8 => blk: {
                try r.matches(pc + 12, &.{0xafbf0014});
                break :blk pc + 16;
            },
            0x27bdffd8 => blk: {
                try r.matches(pc + 12, &.{ 0xafbf0024, 0xafb40020, 0xafb3001c, 0xafb20018, 0xafb10014 });
                break :blk pc + 32;
            },
            else => return Unsupported,
        };
        try eq(try r.target(call, 3), getter);
        try r.matches(call + 4, &.{ 0xafb00010, 0x24100002 });
        const remainder = try r.branch(call + 12, 0x1450);
        try eq(remainder, call + 52);
        try r.matches(call + 16, &.{ 0x24040001, 0x2402ffff });
        try eq(try r.addrPair(call + 24, 0x3c03, call + 28, 0x2463), mgr);
        try r.matches(call + 32, &.{ 0x24040003, 0xa0640038, 0x00402021 });
        const done = try r.target(call + 44, 2);
        try r.matches(call + 48, &.{0xa0640043}); // signed -1, not victory
        try returnOnly(r, done);
        try eq(try r.target(remainder, 3), getter);
        try r.matches(remainder + 4, &.{0x00002821}); // different side, same slot
        return .{ .callback_offset = pc - base, .first_test = .side0_slot0_status2, .marker = 3, .result_byte = -1, .remaining_native_offset = remainder - base };
    }

    try r.matches(pc, &.{0x27bdffe0});
    if (first == 0x24040001) {
        try r.matches(pc + 4, &.{ 0x24040001, 0x00002821, 0xafbf0018, 0xafb10014 });
        try eq(try r.target(pc + 20, 3), getter);
        try r.matches(pc + 24, &.{ 0xafb00010, 0x24030002 });
        if ((try r.word(pc + 32)) >> 16 == 0x1443) {
            // Two independently compiled callbacks: opposite (1,0)==2
            // OR manager word >= threshold -> marker 1/return -1. Otherwise
            // no side-0 status-1 among fifteen -> marker 3/result -1.
            const remainder = try r.branch(pc + 32, 0x1443);
            try eq(remainder, pc + 60);
            try eq(try r.addrPair(pc + 40, 0x3c03, pc + 48, 0xa062), mgr + 56);
            try r.matches(pc + 44, &.{0x24020001});
            const done = try r.target(pc + 52, 2);
            try r.matches(pc + 56, &.{0x2402ffff});
            try eq(try r.addrPair(pc + 36, 0x3c03, pc + 60, 0x8c62), mgr);
            try r.matches(pc + 64, &.{0});
            const threshold: i16 = @bitCast(try r.imm(pc + 68, 0x2842));
            try eq(try r.branch(pc + 72, 0x1440), pc + 96);
            try eq(try r.addrPair(pc + 36, 0x3c03, pc + 76, 0x2463), mgr);
            try r.matches(pc + 80, &.{ 0x24020001, 0xa0620038 });
            try eq(try r.target(pc + 88, 2), done);
            try r.matches(pc + 92, &.{ 0x2402ffff, 0x00008021, 0x24110001, 0x00002021 });
            try statusOneLoop(r, pc + 108, getter, 15);
            try eq(try r.branch(pc + 116, 0x1051), pc + 168);
            try r.matches(pc + 136, &.{0x2402ffff});
            try eq(try r.addrPair(pc + 140, 0x3c03, pc + 144, 0x2463), mgr);
            try r.matches(pc + 148, &.{ 0x24040003, 0xa0640038, 0x00402021 });
            try eq(try r.target(pc + 160, 2), done);
            try r.matches(pc + 164, &.{ 0xa0640043, 0x00001021 });
            try eq(done, pc + 172);
            try returnOnly(r, done);
            return .{ .callback_offset = pc - base, .first_test = .side1_slot0_status2, .marker = 1, .remaining_native_offset = remainder - base, .manager_word_threshold = threshold, .status_one_scan = .{ .first = 0, .exclusive_end = 15 } };
        }
        // Different original: (1,0)==2 OR NONE of side 0 slots 6,7,8
        // have status 1. It does not touch the signed result byte.
        try eq(try r.branch(pc + 32, 0x1043), pc + 76);
        try r.matches(pc + 36, &.{ 0x24100006, 0x24110001, 0x00002021 });
        try statusOneLoop(r, pc + 48, getter, 9);
        try eq(try r.branch(pc + 56, 0x1051), pc + 96);
        try eq(try r.addrPair(pc + 76, 0x3c03, pc + 84, 0xa062), mgr + 56);
        try r.matches(pc + 80, &.{0x24020001});
        try eq(try r.target(pc + 88, 2), pc + 100);
        try r.matches(pc + 92, &.{ 0x2402ffff, 0x00001021 });
        try returnOnly(r, pc + 100);
        return .{ .callback_offset = pc - base, .first_test = .side1_slot0_status2, .marker = 1, .remaining_native_offset = pc + 40 - base, .status_one_scan = .{ .first = 6, .exclusive_end = 9 } };
    }

    // The fourth exception calls an additional original program before it
    // even reads a unit. Expose that unresolved callback, never treat it
    // as immediately true. A return of -1 selects marker 4, not marker 1.
    try r.matches(pc + 4, &.{ 0xafbf0018, 0xafb10014 });
    const aux = try r.target(pc + 12, 3);
    try r.matches(pc + 16, &.{ 0xafb00010, 0x2403ffff });
    try eq(try r.branch(pc + 24, 0x1443), pc + 44);
    try r.matches(pc + 28, &.{0x00008021});
    try eq(try r.addrPair(pc + 32, 0x3c03, pc + 88, 0xa062), mgr + 56);
    try eq(try r.target(pc + 36, 2), pc + 88);
    try r.matches(pc + 40, &.{ 0x24020004, 0x24110001, 0x00002021 });
    try statusOneLoop(r, pc + 52, getter, 15);
    try eq(try r.branch(pc + 60, 0x1051), pc + 100);
    try eq(try r.addrPair(pc + 80, 0x3c03, pc + 88, 0xa062), mgr + 56);
    try r.matches(pc + 84, &.{0x24020001});
    try eq(try r.target(pc + 92, 2), pc + 104);
    try r.matches(pc + 96, &.{ 0x2402ffff, 0x00001021 });
    try returnOnly(r, pc + 104);
    return .{ .callback_offset = pc - base, .first_test = .auxiliary_returns_negative_one, .marker = 4, .remaining_native_offset = pc + 44 - base, .helper_offset = aux - base, .status_one_scan = .{ .first = 0, .exclusive_end = 15 } };
}

fn sideRows(r: Words, pc: u32, units: u32, old: bool) !void {
    // These callbacks establish that the two exchanged bytes actually are
    // formation side indices. Both visit all fifteen 20-byte records in
    // their selected side, not just two arbitrary manager bytes.
    try eq(try r.addrPair(pc + 12, 0x3c02, pc + 20, 0x2453), units);
    try r.matches(pc + 28, &.{ 0x309100ff, 0x00111880, 0x00711821, 0x00031100, 0x00431023, 0xafb20018, 0x00029080 });
    try r.matches(pc + 60, &.{ 0x00102e00, 0x00052e03, 0x00051080, 0x00451021, 0x00021080, 0x00521021, 0x00531021 });
    const step: u32 = if (old) blk: {
        try r.matches(pc + 88, &.{ 0x24030001, 0xa0430008 });
        break :blk pc + 96;
    } else blk: {
        try r.matches(pc + 88, &.{0xa0400008});
        break :blk pc + 92;
    };
    _ = try r.target(step, 3);
    try r.matches(step + 4, &.{ 0x02202021, 0x26100001, 0x2a02000f });
    try eq(try r.branch(step + 16, 0x1440), pc + 64);
    try r.matches(step + 20, &.{0x00102e00});
}

/// Both physical deployment calls are in the same original preparer.
pub const SetupPath = struct { prepare: u32, deploy: u32 };
pub fn setupPath(r: Words, phases: u32) !SetupPath {
    const setup_phase = try r.indexed(phases, 2);
    const prepare = try r.target(setup_phase + 8, 3);
    const deploy = try r.target(prepare + 8, 3);
    try eq(try r.target(prepare + 48, 3), deploy);
    try r.matches(prepare + 12, &.{0});
    try r.matches(prepare + 52, &.{0});
    return .{ .prepare = prepare, .deploy = deploy };
}

fn inspectOriginal(data: []const u8) !Source {
    if (data.len > 0x80200000 - base) return Unsupported;
    const r: Words = .{ .bytes = data };
    const init = try r.indexed(base, 0);
    const tick = try r.indexed(base, 1);
    const mgr = try r.addrPair(init + 20, 0x3c02, init + 24, 0x2444);
    try r.matches(init + 32, &.{0x24030001});
    try eq(try r.addrPair(init + 20, 0x3c02, init + 36, 0xac43), mgr);
    try r.matches(init + 40, &.{0xa0800020});
    try r.matches(tick + 24, &.{ 0x2c620007, 0x1040005f, 0xafbf0014 });
    const phases = try r.addrPair(tick + 36, 0x3c02, tick + 40, 0x2442);
    try r.matches(tick + 44, &.{ 0x00031880, 0x00621821, 0x8c620000, 0, 0x00400008, 0 });
    const path = try setupPath(r, phases);
    const deploy = path.deploy;
    const unit = try statusAccess(r);
    if (mgr < base or mgr > 0x801fff00) return Unsupported;
    try eq(unit.address, mgr + 136);
    const setup = try formation(r, deploy, unit.address);

    // Phase 4 calls the command-row dispatcher; result 100 from the
    // objective wrapper -> dispatcher returns -1 -> caller invokes the
    // marker-selected program. The caller still has phase 5 before
    // teardown; this edge alone cannot resume the field.
    const phase4 = try r.indexed(phases, 4);
    const dispatch = try r.target(phase4, 3);
    try r.matches(phase4 + 4, &.{ 0, 0x2403ffff, 0x1443001e, 0x00001021 });
    try eq(try r.addrPair(phase4 + 20, 0x3c02, phase4 + 24, 0x9044), mgr + 56);
    _ = try r.target(phase4 + 28, 3);
    try r.matches(phase4 + 40, &.{0x24020005});
    try r.matches(dispatch + 0x58, &.{ 0x8c420008, 0, 0x10400003, 0, 0x0040f809, 0 });
    try r.matches(dispatch + 0xa0, &.{ 0x8c420010, 0, 0x10400004, 0x24110001, 0x0040f809, 0, 0x00408821 });
    const commands = try r.addrPair(dispatch + 0xe8, 0x3c03, dispatch + 0xec, 0x2463);
    try r.matches(dispatch + 0xf4, &.{ 0x000410c0, 0x00441023, 0x00021080, 0x00431021 }); // 28-byte rows
    try r.matches(dispatch + 0x1ac, &.{0x24020064});
    try eq(try r.branch(dispatch + 0x1b0, 0x1222), dispatch + 0x234);
    try eq(try r.target(dispatch + 0x234, 2), dispatch + 0x280);
    try r.matches(dispatch + 0x238, &.{0x2402ffff});
    try returnOnly(r, dispatch + 0x280);
    const wrapper = try r.indexed(commands + 2 * 28 + 16, 0);
    try r.matches(wrapper, &.{0x27bdffe8});
    try r.matches(wrapper + 8, &.{0xafbf0010});
    try eq(try r.addrPair(wrapper + 4, 0x3c02, wrapper + 16, 0xa040), mgr + 62);
    const callback = try r.target(wrapper + 12, 3);
    try r.matches(wrapper + 20, &.{ 0x00402021, 0x2403ffff, 0x10830002, 0x24020064, 0x24020006, 0x8fbf0010, 0x27bd0018, 0x03e00008, 0 });

    // Command 27's enter callback interchanges two distinct side selectors.
    // In that callback the manager word increments alongside byte +32. Do
    // not reinterpret it as completed player turns or use a default clock.
    const switcher = try r.indexed(commands + 27 * 28 + 8, 0);
    const lhs = try r.addrPair(switcher + 8, 0x3c10, switcher + 12, 0x8204);
    const rhs = try r.addrPair(switcher + 28, 0x3c05, switcher + 32, 0x90a2);
    if (lhs == rhs) return Unsupported;
    try eq(try r.addrPair(switcher + 8, 0x3c10, switcher + 36, 0x8203), lhs);
    try r.matches(switcher + 40, &.{ 0x00022600, 0x00042603 });
    try eq(try r.addrPair(switcher + 8, 0x3c10, switcher + 48, 0xa202), lhs);
    try sideRows(r, try r.target(switcher + 20, 3), unit.address, true);
    try sideRows(r, try r.target(switcher + 52, 3), unit.address, false);
    try eq(try r.addrPair(switcher + 28, 0x3c05, switcher + 56, 0xa0a3), rhs);
    try eq(try r.addrPair(switcher + 80, 0x3c04, switcher + 84, 0x2485), mgr);
    try eq(try r.addrPair(switcher + 80, 0x3c04, switcher + 88, 0x8c82), mgr);
    try r.matches(switcher + 92, &.{ 0x90a30020, 0x24420001, 0x24630001 });
    try eq(try r.addrPair(switcher + 80, 0x3c04, switcher + 104, 0xac82), mgr);
    try r.matches(switcher + 108, &.{0xa0a30020});

    _ = try r.word(setup.source);
    const offset: usize = setup.source - base;
    if (data.len - offset < 210) return Unsupported;
    var out: Source = .{
        .init_kind = setup.kind,
        .deployment_offset = @intCast(offset),
        .rows = undefined,
        .status_read_offset = unit.read - base,
        .status_write_offset = unit.write - base,
        .writes_two_case_offset = unit.set_two - base,
        .commands = .{
            .table_offset = commands - base,
            .row_bytes = 28,
            .objective_step = .{ .row = 2, .callback_byte = 16, .program_offset = wrapper - base },
            .switch_enter = .{ .row = 27, .callback_byte = 8, .program_offset = switcher - base },
            .switch_unit_byte = 8,
        },
        .save_assignment_input = setup.save_read,
        .after_rows = setup.after,
        .objective = try objective(r, callback, unit.read, mgr),
    };
    for (&out.rows, 0..) |*side, n| for (side, 0..) |*row, slot| {
        const p = offset + (n * 15 + slot) * 7;
        row.* = .{ .coordinate_0 = data[p], .coordinate_1 = data[p + 1], .status = data[p + 2], .source_ids = data[p + 3 ..][0..3].*, .selector = data[p + 6] };
    };
    return out;
}

/// Decode the physical WAR extent selected by the existing SLUS route, not
/// WAR_DAT.BIN or a named scenario. Unknown code fails closed.
pub fn inspect(data: []const u8) error{UnverifiedWarUnitProgram}!Source {
    return inspectOriginal(data) catch Unsupported;
}

test "only an original deployment program may claim rows or an objective" {
    var empty: [210]u8 = @splat(0);
    try std.testing.expectError(Unsupported, inspect(&empty));
    // Real 280_GAME/WAR_DAT.BIN is this length and all zero on this disc.
    // A plausible standalone row isn't a registered formation either.
    empty[2] = 1;
    try std.testing.expectError(Unsupported, inspect(&empty));
    // A bare JR RA after a nested JAL would return to the getter, not the
    // caller of the objective. It cannot certify a terminal result.
    std.mem.writeInt(u32, empty[0..4], 0x03e00008, .little);
    try std.testing.expectError(error.UnsupportedWarCompletion, returnOnly(.{ .bytes = &empty }, base));
}

test "sixteen original WAR deployments and objective boundaries retain source state, not guessed results" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_WAR_DIR") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    // Independent raw-table offsets and side counts; no retail data in test
    // fixtures, no runtime state, and no cross-scenario filename dispatch.
    const Fixture = struct { offset: u32, ones: [2]u8 };
    const expected = [_]Fixture{
        .{ .offset = 0xa7c84, .ones = .{ 0, 6 } },
        .{ .offset = 0xa88c8, .ones = .{ 4, 8 } },
        .{ .offset = 0xa98ac, .ones = .{ 5, 9 } },
        .{ .offset = 0xa7ab0, .ones = .{ 3, 8 } },
        .{ .offset = 0xaa180, .ones = .{ 9, 0 } },
        .{ .offset = 0xa79a0, .ones = .{ 10, 7 } },
        .{ .offset = 0xa8c3c, .ones = .{ 1, 12 } },
        .{ .offset = 0xa883c, .ones = .{ 1, 8 } },
        .{ .offset = 0xa8de4, .ones = .{ 0, 0 } },
        .{ .offset = 0xa8974, .ones = .{ 7, 0 } },
        .{ .offset = 0xa7a50, .ones = .{ 7, 9 } },
        .{ .offset = 0xa7dfc, .ones = .{ 14, 9 } },
        .{ .offset = 0xaab00, .ones = .{ 13, 0 } },
        .{ .offset = 0xaa9d4, .ones = .{ 7, 12 } },
        .{ .offset = 0xa74b8, .ones = .{ 2, 9 } },
        .{ .offset = 0xa7ea0, .ones = .{ 13, 8 } },
    };
    var statuses: [6]usize = @splat(0);
    var common: usize = 0;
    for (expected, 1..) |ex, i| {
        var name: [32]u8 = undefined;
        const data = try dir.readFileAlloc(io, try std.fmt.bufPrint(&name, "WAR_{d:0>2}.BIN", .{i}), a, .limited(0x100000));
        defer a.free(data);
        const source = try inspectOriginal(data);
        try std.testing.expectEqual(ex.offset, source.deployment_offset);
        try std.testing.expectEqual(@as(InitKind, if (i == 4) .overlay_rows_with_id8_filter else if (i < 6) .overlay_rows else .overlay_rows_with_save_inputs), source.init_kind);
        const original_save: ?SaveInput = if (i >= 6) .{ .offset = 0x80d8, .count = 28 } else null;
        try std.testing.expectEqual(original_save, source.save_assignment_input);
        var after: [2]?Adjustment = @splat(null);
        if (i == 5) after[0] = .{ .side = 0, .slot = 0, .field = 7, .value = 0, .if_story_clear = .{ .byte = 0x10, .mask = 0x40 } };
        if (i == 8) {
            after[0] = .{ .side = 0, .slot = 5, .field = 3, .value = 0xff };
            after[1] = .{ .side = 0, .slot = 5, .field = 4, .value = 0xff };
        }
        try std.testing.expectEqual(after, source.after_rows);
        try std.testing.expectEqual(@as(u8, 2), source.commands.objective_step.row);
        try std.testing.expectEqual(@as(u8, 16), source.commands.objective_step.callback_byte);
        try std.testing.expectEqual(@as(u8, 27), source.commands.switch_enter.row);
        try std.testing.expectEqual(@as(u8, 8), source.commands.switch_enter.callback_byte);
        var ones: [2]u8 = @splat(0);
        for (source.rows, 0..) |side, n| for (side, 0..) |row, slot| {
            const reach = ex.offset + 7 * (15 * n + slot);
            try std.testing.expectEqualSlices(u8, data[reach..][0..7], &.{ row.coordinate_0, row.coordinate_1, row.status, row.source_ids[0], row.source_ids[1], row.source_ids[2], row.selector });
            try std.testing.expect(row.status < statuses.len);
            statuses[row.status] += 1;
            if (row.status == 1) ones[n] += 1;
        };
        try std.testing.expectEqual(ex.ones, ones);
        const o = source.objective;
        switch (i) {
            1, 3, 5 => {
                try std.testing.expectEqual(ObjectiveEdge.side1_slot0_status2, o.first_test);
                try std.testing.expectEqual(@as(u8, 1), o.marker);
                try std.testing.expect(o.result_byte == null);
                const low: u8 = if (i == 5) 6 else 0;
                try std.testing.expectEqual(Scan{ .first = low, .exclusive_end = if (i == 5) 9 else 15 }, o.status_one_scan.?);
                const threshold: ?i16 = if (i == 5) null else if (i == 1) 4 else 14;
                try std.testing.expectEqual(threshold, o.manager_word_threshold);
            },
            2 => {
                try std.testing.expectEqual(ObjectiveEdge.auxiliary_returns_negative_one, o.first_test);
                try std.testing.expectEqual(@as(u8, 4), o.marker);
                try std.testing.expect(o.helper_offset != null and o.result_byte == null);
                try std.testing.expectEqual(Scan{ .first = 0, .exclusive_end = 15 }, o.status_one_scan.?);
            },
            else => {
                common += 1;
                try std.testing.expectEqual(ObjectiveEdge.side0_slot0_status2, o.first_test);
                try std.testing.expectEqual(@as(u8, 3), o.marker);
                try std.testing.expectEqual(@as(?i8, -1), o.result_byte);
                try std.testing.expect(o.remaining_native_offset > o.callback_offset);
            },
        }
        // Four independent ownership boundaries: status from the setter,
        // genuine source case passing literal 2, counter writeback, and
        // command 2 wrapper's classification of objective -1.
        const r: Words = .{ .bytes = data };
        const deploy = try r.target(base + 0x37b4, 3) - base;
        const seed_store: u32 = switch (source.init_kind) {
            .overlay_rows => 0x98,
            .overlay_rows_with_id8_filter => 0x9c,
            .overlay_rows_with_save_inputs => 0xa8,
        };
        const old_side = try r.target(base + source.commands.switch_enter.program_offset + 20, 3) - base;
        const negatives = [_]usize{ old_side + 92, deploy + seed_store, source.status_write_offset + 72, source.writes_two_case_offset + 20, source.commands.switch_enter.program_offset + 104, source.commands.objective_step.program_offset + 32 };
        for (negatives) |off| {
            data[off] ^= 1;
            try std.testing.expectError(Unsupported, inspect(data));
            data[off] ^= 1;
        }
        data[o.callback_offset + 4] ^= 1;
        try std.testing.expectError(Unsupported, inspect(data));
        data[o.callback_offset + 4] ^= 1;
        if (source.save_assignment_input != null) {
            data[deploy + 0x464] ^= 1;
            try std.testing.expectError(Unsupported, inspect(data));
            data[deploy + 0x464] ^= 1;
        }
        // The existing scoped war diagnostic uses this same flat ZON record.
        const zon = @import("compiler_shared").zon_fmt;
        const encoded = try zon.stringifyAlloc(a, source);
        defer a.free(encoded);
        const decoded = try zon.parseFromSlice(Source, a, encoded, .{});
        defer decoded.deinit();
        try std.testing.expectEqual(source, decoded.value);
    }
    try std.testing.expectEqual(@as(usize, 12), common);
    try std.testing.expectEqual([6]usize{ 276, 201, 0, 1, 1, 1 }, statuses);
}
