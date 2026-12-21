//! Follow only exact A60 starts already established by the production control-
//! flow walker. Keep caller identity even when no room or facility can bind.
const std = @import("std");
const wire = @import("s2_merchants");
const catalogue = @import("s2_item_catalogue");
const native = @import("s2_service_programs.zig");
const manifest = @import("s2_scene_sources.zig");
const opcodes = @import("s2_opcode_coverage.zig");
const catalog = @import("compiler_shared").catalog;

pub const Collector = struct {
    source: native.Source,
    areas: std.ArrayList(wire.Area) = .empty,
    pub fn open(io: std.Io, gpa: std.mem.Allocator, image: anytype, exe: []const u8, files: []const catalog.CatalogEntry) !Collector {
        return .{ .source = try native.Source.open(io, gpa, image, exe, files) };
    }
    pub fn openForProfile(io: std.Io, gpa: std.mem.Allocator, image: anytype, profile: *const @import("s2_release.zig").Profile, exe: []const u8, files: []const catalog.CatalogEntry) !Collector {
        return .{ .source = try native.Source.openForProfile(io, gpa, image, profile, exe, files) };
    }
    pub fn observe(c: *Collector, a: std.mem.Allocator, scratch: std.mem.Allocator, exe: []const u8, o: manifest.Overlay, raw: []const u8, calls: []const opcodes.ModuleCall) !void {
        const flag = c.source.areaFlag(exe, o.region, o.area, o.lba, o.bytes);
        if ((flag != null) != (o.registered and o.region < 11)) return error.BadS2ServiceAreaRegistration;
        var records: std.ArrayList(wire.Resource) = .empty;
        const sites = try a.alloc(wire.Site, calls.len);
        for (calls, sites) |call, *s| {
            const start = @as(usize, call.script_offset) + call.pc;
            if (start > raw.len or raw.len - start < call.bytes) return error.S2ServiceScriptMismatch;
            const ins = raw[start..][0..call.bytes];
            if (ins.len < 8 or ins[0] != 0x60 or @as(usize, ins[7]) + 8 != ins.len or !std.mem.eql(u8, &catalog.sha256Hex(ins), &call.sha256)) return error.S2ServiceScriptMismatch;
            const sc = for (o.scenes) |scene| {
                if (scene.logical == call.scene) break scene;
            } else return error.S2ServiceScriptMismatch;
            const hex = try a.alloc(u8, ins.len * 2);
            for (ins, 0..) |b, i| hex[i * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{b}, .lower);
            s.* = .{ .scene = call.scene, .event = call.event, .pc = call.pc, .script_offset = call.script_offset, .room_id = sc.room_id, .instruction_hex = hex };
            s.hold = switch (ins[1]) {
                7, 9, 11, 13, 15, 31 => if (flag == null) .no_area_registration else null,
                else => .unsupported_module,
            };
            if (s.hold != null) continue;
            const bound = try c.source.resolve(scratch, ins[1], flag.?, raw, ins[8..]) orelse {
                s.hold = .unbound_row;
                continue;
            };
            const r = bound.receipt;
            for (records.items, 0..) |old, i| {
                if (r.physical_selector == old.program and r.resource_index == old.index and r.resource_table_offset == old.table_offset and r.row_offset == old.row_offset) {
                    s.resource = @intCast(i);
                    break;
                }
            }
            if (s.resource != null) continue;
            s.resource = @intCast(records.items.len);
            var record = wire.Resource{ .program = r.physical_selector, .index = r.resource_index, .table_offset = r.resource_table_offset, .row_offset = r.row_offset, .potch_per_member = bound.inn_rate };
            if (bound.primary) |shelf| {
                const list = try a.alloc(wire.Key, shelf.primary.len);
                for (list, shelf.primary) |*to, k| to.* = .{ .category = k.category, .index = k.index };
                record.shelf = .{ .primary_offset = shelf.table_offset, .secondary_count_byte = shelf.secondary_count_byte, .primary = list };
            }
            try records.append(a, record);
        }
        try c.areas.append(a, .{ .id = o.id, .region = o.region, .area = o.area, .lba = @intCast(o.lba), .bytes = @intCast(o.bytes), .sha256 = o.sha256, .loader_flag = flag, .resources = try records.toOwnedSlice(a), .sites = sites });
    }
    pub fn write(c: *const Collector, io: std.Io, a: std.mem.Allocator, dir: std.Io.Dir, scope: []const u8, exe: []const u8, event_sha: []const u8, scene_sha: []const u8) ![64]u8 {
        return c.writeWithMode(io, a, dir, scope, exe, catalogue.retail_stamp, event_sha, scene_sha, false);
    }
    pub fn writeWithMode(c: *const Collector, io: std.Io, a: std.mem.Allocator, dir: std.Io.Dir, scope: []const u8, exe: []const u8, item_stamp: []const u8, event_sha: []const u8, scene_sha: []const u8, regional: bool) ![64]u8 {
        var modules: [12]wire.Program = undefined;
        for (&c.source.programs, &modules) |*m, *out| out.* = .{ .selector = m.selector, .file = m.file, .lba = m.lba, .size = m.size, .entry_offset = m.entry_offset, .sha256 = &m.sha256 };
        const p = wire.Packet{ .schema = wire.schema, .scope = scope, .executable_sha256 = exe, .item_catalogue_sha256 = item_stamp, .event_packet_sha256 = event_sha, .scene_sources_sha256 = scene_sha, .programs = modules, .areas = c.areas.items, .coverage = wire.measure(c.areas.items) };
        const bytes = if (regional) try p.encodeRegional(a, item_stamp) else try p.encode(a);
        defer a.free(bytes);
        try dir.writeFile(io, .{ .sub_path = "s2_merchants.zon", .data = bytes });
        return catalog.sha256Hex(bytes);
    }
};
