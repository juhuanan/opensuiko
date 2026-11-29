const std = @import("std");
const character = @import("character");

pub const Definition = struct {
    schema: []const u8,
    member: []const u8,
    minimum_tier: u8,
    level_advances: u8,
    seed: character.OwnedMember,

    pub fn validate(self: Definition, rules: character.Rules) !void {
        if (!std.mem.eql(u8, self.schema, "suikoden-recruitment/1") or
            !std.mem.eql(u8, self.member, "maas") or
            !std.mem.eql(u8, self.seed.member.id, self.member) or
            self.minimum_tier != 1 or self.level_advances != 17) return error.InvalidRecruitment;
        try rules.validate(self.seed);
        const profile = rules.profile(self.member).?;
        const weapon = profile.weapon orelse return error.InvalidRecruitment;
        if (self.seed.stats.attack < weapon.powers[weapon.initial_level - 1]) return error.InvalidRecruitment;
    }

    pub fn drawCount(self: Definition) usize {
        return @as(usize, @min(self.level_advances, 99 - self.seed.level)) * 7;
    }
};

// Event growth uses raw STR; battle profiles include their initial weapon power.
pub fn prepare(definition: Definition, rules: character.Rules, draws: []const u15) !character.OwnedMember {
    try definition.validate(rules);
    if (draws.len != definition.drawCount()) return error.InvalidRecruitmentDraws;
    var owned_member = definition.seed;
    const profile = rules.profile(definition.member).?;
    owned_member.member.id = profile.id;
    owned_member.member.name = profile.name;
    const weapon = profile.weapon.?;
    const initial_power = weapon.powers[weapon.initial_level - 1];
    owned_member.stats.attack -= initial_power;
    var cursor: usize = 0;
    while (cursor < draws.len) : (cursor += 7) rules.levelUp(&owned_member, draws[cursor..][0..7].*);
    owned_member.stats.attack += initial_power;
    rules.refillMagic(&owned_member);
    try rules.validate(owned_member);
    return owned_member;
}
