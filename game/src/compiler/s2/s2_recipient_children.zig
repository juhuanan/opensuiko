//! Normalize native small-particle asset identities and active-row lifetimes.
//! Registering this data does not emulate the CD queue or run an effect.
const std = @import("std");
const form = @import("s2_ordinary_formations");
const child = form.feedback.child;
const anim = @import("s2_sprite_sequence_source.zig");
const cat = @import("compiler_shared").catalog;
fn hash(d: []const u8, s: []const u8) bool {
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(d, &h, .{});
    return std.mem.eql(u8, &std.fmt.bytesToHex(h, .lower), s);
}
fn read(d: []const u8, o: usize) !u32 {
    if (o > d.len or d.len - o < 4) return error.UnboundS2ChildBank;
    return std.mem.readInt(u32, d[o..][0..4], .little);
}
fn ptr(d: []const u8, o: usize) !u32 {
    const v = try read(d, o);
    if (v < 0x80055000 or v & 3 != 0 or v - 0x80055000 >= d.len) return error.UnboundS2ChildBank;
    return v - 0x80055000;
}
pub fn acquire(a: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, image: anytype, entries: []const cat.CatalogEntry, exe: []const u8, fst: []const u8, ordinary: form.Catalog) !?child.Packet {
    // Only request physical slices referenced by a real original program in
    // this package. This isn't inferred from a formation or enemy name.
    var ids: std.StaticBitSet(256) = .empty;
    for (ordinary.areas) |area| for (area.enemies) |e| if (e.programs) |progs| if (progs.recipient_program) |plan| for (plan.steps) |step| if (step.op == .child and step.op.child.group == 1 and step.op.child.resource <= 255) {
        ids.set(@intCast(step.op.child.resource));
    };
    if (ids.count() == 0) return null;
    if (!hash(exe, "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1") or !hash(fst, "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2")) return error.UnboundS2ChildBank;
    // FST post-confirm table[12] -> work+3508. A pending read alone never
    // authorizes runtime contact dispatch, and no second FST read is needed.
    if (try read(fst, 0x800301bc - 0x8002b000) != 0x8c420030 or try read(fst, 0x800301c4 - 0x8002b000) != 0xaea20db4) return error.UnboundS2ChildBank;
    const ent = try cat.findEntry(entries, "CDROM/160_BFDA/BF_DAT.BIN");
    const body = exe[2048..];
    const eb = try read(exe, 24);
    if (ent.dir or ent.size != try cat.vword(body, eb, 0x800e983c) or ent.lba != try cat.vword(body, eb, 0x800e9840)) return error.UnboundS2ChildBank;
    const b = try image.extract(io, gpa, ent.lba, ent.size);
    defer gpa.free(b);
    if (!hash(b, "1267095de46454ace926ca09b2f5cd4318d0cdc16e2cb33a88bcd7c2a2f3a24f")) return error.UnboundS2ChildBank;
    const desc = try ptr(b, 0);
    const effects = try ptr(b, desc + 8);
    const sect = try ptr(b, effects + 48);
    var result: child.Packet = .{ .lba = @intCast(ent.lba), .extent = @intCast(ent.size), .descriptor = desc, .effects = effects, .section = sect, .sequences = try ptr(b, sect + 28), .scripts = undefined, .visuals = undefined };
    for (&result.scripts, 0..) |*s, i| {
        const pc = try cat.vword(body, eb, 0x800ee0f4 + 4 * @as(u32, @intCast(i)));
        const angle = try cat.vword(body, eb, 0x8006c780 + 4 * @as(u32, @intCast(i)));
        if (angle != 0x800c1360 and angle != 0x800c13a0) return error.UnboundS2ChildBank;
        var pos: usize = pc - eb;
        var ticks: u8 = 0;
        var flags: u16 = 3;
        var started = false;
        for (0..100) |_| {
            const head = try read(body, pos);
            const op: u16 = @truncate(head);
            const arg: u16 = @truncate(head >> 16);
            const width: u8 = switch (op) {
                0 => {
                    if (!started or flags != 4) return error.UnboundS2ChildBank;
                    break;
                },
                2 => blk: {
                    if (flags != 39 or arg == 0 or arg > 255) return error.UnboundS2ChildBank;
                    started = true;
                    ticks = try std.math.add(u8, ticks, @intCast(arg));
                    break :blk 4;
                },
                12 => blk: {
                    if (started) return error.UnboundS2ChildBank;
                    flags |= arg;
                    break :blk 4;
                },
                13 => blk: {
                    if (!started) return error.UnboundS2ChildBank;
                    flags &= ~arg;
                    break :blk 4;
                },
                3 => 10,
                5, 10, 11, 15, 16 => 4,
                7, 14 => 8,
                8, 9 => 6,
                else => return error.UnboundS2ChildBank,
            };
            pos += width;
        } else return error.UnboundS2ChildBank;
        s.* = .{ .source = pc, .active_ticks = ticks, .random_angle = angle == 0x800c1360 };
    }
    var visuals: std.ArrayList(child.Visual) = .empty;
    var it = ids.iterator(.{});
    while (it.next()) |id| {
        const m = try anim.readSequence(b, 0x80055000, sect, @intCast(id));
        var clip = m.sequence;
        clip.frames = try a.dupe(form.feedback.Frame, clip.frames);
        try visuals.append(a, .{ .row = @intCast(m.row_offset), .clip = clip });
    }
    result.visuals = try visuals.toOwnedSlice(a);
    result.resident = try resident(a, body, eb);
    try result.validate();
    return result;
}

fn signed(b: []const u8, at: usize) !i16 {
    if (at > b.len or b.len - at < 2) return error.UnboundS2ResidentEffects;
    return std.mem.readInt(i16, b[at..][0..2], .little);
}
fn angles(b: []const u8, at: usize) !child.AngleRange {
    return .{ .low = try signed(b, at + 2), .high = try signed(b, at) };
}
fn resident(a: std.mem.Allocator, b: []const u8, eb: u32) !child.Resident {
    // Original constructor C75C4..75D8 instantiates the same 32 strip rows,
    // each with cap ten. Digits are from the resident CF604 sprite owner.
    if (eb != 0x8006b000 or try cat.vword(b, eb, 0x800c75c8) != 0x2406000a or try cat.vword(b, eb, 0x800cf60c) != 0x8c440dac) return error.UnboundS2ResidentEffects;
    var out: child.Resident = undefined;
    for (&out.sprays, 0..) |*s, i| {
        const at = 0x800ee10c - eb + 12 * i;
        s.* = .{ .radius = b[at + 1], .ticks = b[at + 3], .scales = .{ try signed(b, at + 4), try signed(b, at + 6) }, .angles = try angles(b, at + 8) };
        out.fast_strip_end[i] = b[0x800ee148 - eb + 8 * i + 1] != 0;
    }
    for (&out.plumes, 0..) |*p, i| {
        const at = 0x800ee2c8 - eb + 8 * i;
        p.* = .{ try angles(b, at), try angles(b, at + 4) };
    }
    for (&out.digits, 0..) |*d, i| {
        const sel = try anim.readSequence(b, eb, 0x800f0eb0 - eb, @intCast(i));
        var clip = sel.sequence;
        clip.frames = try a.dupe(form.feedback.Frame, clip.frames);
        d.* = .{ .row = eb + @as(u32, @intCast(sel.row_offset)), .clip = clip };
    }
    try out.validate();
    return out;
}
