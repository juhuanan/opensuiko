//! Ordinary battle's next command program. This is material for an issued read,
//! not evidence that the acting party, KO work, or command window has finished.
const std = @import("std");
pub const sheet = @import("s2_battle_status_sheet.zig");
pub const commands = @import("s2_battle_menu_rules.zig");
pub const Bag = @import("s2_battle_bag.zig").Bag;

pub const Class = struct {
    decay: u8,
    retain_at: u8,
    hit_base: u8,
    hit_scale: u8,

    pub const Reaction = struct { value: u8, status: u32 };
    /// SEC C67C followed by B868/D48C. The below-threshold branch clears
    /// the meter even when status 11 wasn't set. Passing never grants it.
    /// Caller owns native round >=2, living actor, current status and rune check.
    pub fn afterDecay(c: Class, current: u8, status: u32, has_rune_87: bool) !Reaction {
        if (current > 100 or c.decay > 100 or c.retain_at > 100) return error.InvalidS2HitMeter;
        const v = current -| c.decay;
        if (!has_rune_87 and v < c.retain_at) return .{ .value = 0, .status = status & ~@as(u32, 0x20000) };
        return .{ .value = v, .status = status };
    }
};

/// All numbers here describe the compiler's original source, never callable
/// native function pointers. Both the first and subsequent programs can enqueue it.
pub const Packet = struct {
    selector: u8,
    lba: u32,
    bytes: u32,
    destination: u32,
    header_offset: u32,
    init_offset: u32,
    pilot_offset: u32,
    class_table_offset: u32,
    classes: [6]Class,
    // BOOT/ALL fixed rows, saved separately from mutable combat effects.
    // The source contains three out-of-table class tags: they remain held.
    opening_classes: [83]u8,
    status_sheet: ?sheet.Manifest = null,
    record_pages: ?sheet.RecordManifest = null,
    command_rules: ?commands.Rules = null,

    pub fn classFor(p: *const Packet, cid: u8) !Class {
        if (cid >= p.opening_classes.len) return error.UnboundS2ContinuationClass;
        const t = p.opening_classes[cid];
        if (t >= p.classes.len) return error.UnboundS2ContinuationClass;
        return p.classes[t];
    }

    pub fn validate(p: *const Packet) !void {
        if (p.status_sheet) |m| try m.validate();
        if (p.record_pages) |m| try m.validate();
        if (p.command_rules) |r| try r.validate();
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        for ([8]u32{ p.selector, p.lba, p.bytes, p.destination, p.header_offset, p.init_offset, p.pilot_offset, p.class_table_offset }) |v| {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, v, .little);
            h.update(&b);
        }
        for (p.classes) |c| h.update(&[4]u8{ c.decay, c.retain_at, c.hit_base, c.hit_scale });
        h.update(&p.opening_classes);
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(h.finalResult(), .lower), "1cb84a6380f408427d7aa13b5d7bad7bee0db982594f5d10c4be55b70157d808"))
            return error.UnboundS2SecondPilot;
    }

    /// Supply the already loaded material for exactly the pending read. Porting
    /// doesn't require simulated disc latency. Only the actual resource owner
    /// can accept this borrow, call the checked initializer, and advance its queue.
    pub fn forRead(p: *const Packet, selector: u8, read: anytype, lease: Lease) !Resource {
        try p.validate();
        if (!p.matches(selector, read, lease)) return error.WrongS2SecondPilotRead;
        return .{ .packet = p, .read_owner = read, .lease = lease };
    }
    fn matches(p: *const Packet, selector: u8, read: anytype, lease: Lease) bool {
        return lease.generation != 0 and lease.issue != 0 and !read.completed and
            selector == p.selector and read.lba == p.lba and read.bytes == p.bytes and read.destination == p.destination;
    }
};

/// The scheduler's own lifetime and logical issue sequence; not the native
/// wrapping turn byte. No duplicate runtime state or completion bit is kept here.
pub const Lease = struct { owner: *const anyopaque, visit: u64, generation: u64, issue: u64 };
pub const Resource = struct {
    packet: *const Packet,
    read_owner: *const anyopaque,
    lease: Lease,
    /// Later work must borrow the same issued read after the initializer
    /// marked it complete. It cannot submit another physical program read.
    pub fn isCompletedFor(r: Resource, read: anytype, lease: Lease) bool {
        return read.completed and r.read_owner == @as(*const anyopaque, @ptrCast(read)) and std.meta.eql(r.lease, lease) and
            lease.generation != 0 and lease.issue != 0 and r.packet.selector == 109 and read.lba == r.packet.lba and
            read.bytes == r.packet.bytes and read.destination == r.packet.destination;
    }
    pub fn isFor(r: Resource, p: *const Packet, read: anytype, lease: Lease) bool {
        return r.packet == p and r.read_owner == @as(*const anyopaque, @ptrCast(read)) and std.meta.eql(r.lease, lease) and
            p.matches(p.selector, read, lease);
    }
};

test "next-round threshold probes before clearing the stored hit meter" {
    const c = Class{ .decay = 5, .retain_at = 80, .hit_base = 15, .hit_scale = 10 };
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 0, .status = 0x80 }, try c.afterDecay(34, 0x80, false));
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 0, .status = 0x80 }, try c.afterDecay(84, 0x20080, false));
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 80, .status = 0x20080 }, try c.afterDecay(85, 0x20080, false));
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 80, .status = 0x80 }, try c.afterDecay(85, 0x80, false));
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 29, .status = 0x80 }, try c.afterDecay(34, 0x80, true));
    try std.testing.expectEqualDeep(Class.Reaction{ .value = 0, .status = 0x20000 }, try c.afterDecay(2, 0x20000, true));
    try std.testing.expectError(error.InvalidS2HitMeter, c.afterDecay(101, 0, false));
}
