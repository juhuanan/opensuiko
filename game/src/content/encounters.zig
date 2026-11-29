const std = @import("std");

pub const Region = enum { a, b, c, d, e, f, g, h, z };

pub const WorldPosition = struct { x: i32, y: i32, z: i32 };

pub const Spawn = struct {
    // One-based ID within this region's enemy roster.
    enemy_id: u8,
    world: WorldPosition,
};

pub const Encounter = struct {
    selector: u8,
    slots: [6]?Spawn,
};

pub const Area = struct {
    region: Region,
    encounters: []const Encounter,
};

pub const Packet = struct {
    pub const schema_id = "suikoden-world-encounters/1";

    schema: []const u8 = schema_id,
    areas: []const Area,
    content_sha256: []const u8 = "",

    pub fn validate(self: Packet) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedEncounterSchema;
        const regions = std.enums.values(Region);
        if (self.areas.len != regions.len) return error.InvalidEncounterAreas;
        for (self.areas, regions) |area, region| {
            if (area.region != region) return error.InvalidEncounterAreas;
            if (area.encounters.len == 0 or area.encounters.len > 64) return error.InvalidEncounterCount;
            for (area.encounters, 1..) |encounter, selector| {
                if (encounter.selector != selector) return error.InvalidEncounterSelector;
                for (encounter.slots) |slot| {
                    if (slot) |spawn| {
                        if (spawn.enemy_id == 0) return error.InvalidEnemyId;
                    }
                }
            }
        }
    }
};
