//! Selection contract shared by source-evidence packets. A scoped field
//! includes its matching world section; the caller authenticates every
//! physical row, not just its name or the size of the selection.
const std = @import("std");
pub fn validate(areas: anytype, scope: []const u8) error{InvalidS2PhysicalScope}!void {
    if (areas.len == 0 or areas.len > 244) return error.InvalidS2PhysicalScope;
    var field_regions: [11]bool = @splat(false);
    var world_slots: [11]bool = @splat(false);
    var n_fields: usize = 0;
    for (areas, 0..) |a, i| {
        for (areas[0..i]) |p| {
            if (std.mem.eql(u8, a.id, p.id) or (a.region == p.region and a.area == p.area)) return error.InvalidS2PhysicalScope;
        }
        if (a.region == 12) {
            if (a.area >= world_slots.len or a.id.len != 2 or a.id[0] != 'W' or a.id[1] != 'A' + a.area)
                return error.InvalidS2PhysicalScope;
            world_slots[a.area] = true;
        } else {
            if (a.region >= field_regions.len or a.id.len != 4 or a.id[0] != 'V' or a.id[1] != 'A' + a.region or
                a.id[2] < '0' or a.id[2] > '9' or a.id[3] < '0' or a.id[3] > '9') return error.InvalidS2PhysicalScope;
            const physical = (a.id[2] - '0') * 10 + (a.id[3] - '0');
            if (physical == 0 or a.area != physical - 1) return error.InvalidS2PhysicalScope;
            field_regions[a.region] = true;
            n_fields += 1;
        }
    }
    for (field_regions, world_slots) |field, world| if (field != world) return error.InvalidS2PhysicalScope;
    if (std.ascii.eqlIgnoreCase(scope, "all")) {
        if (areas.len != 244 or n_fields != 233) return error.InvalidS2PhysicalScope;
        for (world_slots) |present| if (!present) return error.InvalidS2PhysicalScope;
    } else if (std.ascii.eqlIgnoreCase(scope, "chapter1")) {
        if (n_fields != 26 or areas.len != 27 or !field_regions[0]) return error.InvalidS2PhysicalScope;
    } else {
        const requested = if (std.ascii.eqlIgnoreCase(scope, "opening")) "VA01,VA05,VA09" else scope;
        var it = std.mem.splitScalar(u8, requested, ',');
        var matched: [244]bool = @splat(false);
        var count: usize = 0;
        while (it.next()) |raw| {
            const id = std.mem.trim(u8, raw, " \t\r\n");
            if (id.len == 0) continue;
            for (areas, 0..) |a, i| {
                if (a.region != 12 and std.ascii.eqlIgnoreCase(id, a.id)) {
                    if (!matched[i]) count += 1;
                    matched[i] = true;
                    break;
                }
            } else return error.InvalidS2PhysicalScope;
        }
        if (count != n_fields) return error.InvalidS2PhysicalScope;
    }
}
