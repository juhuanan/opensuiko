//! Authored BOOT inputs to a fresh US New Game, not a live roster, save,
//! equipment change or recruitment event. No native row is an S1 item ID.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const items = @import("s2_item_catalogue");
const roster = @import("s2_roster");
const zon = @import("zon_load");
pub const name_input = @import("s2_title_name_input");
pub const schema = "suikoden2-initial-party/1";
pub const path = "s2_start_party";
pub const max_bytes = 160 * 1024;
pub const Bag = forms.second_pilot.Bag;
pub const Held = forms.strike.target.Accessory;
pub const Source = roster.Source;
pub const random = @import("s2_random_origin.zig");
pub const growth = @import("s2_level_growth");
pub const names = @import("s2_actor_names");
const Sha = std.crypto.hash.sha2.Sha256;
fn equal(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}
pub const originals = [3]Source{
    .{ .path = "CDROM/270_BOOT/BOOT.BIN", .lba = 120774, .bytes = 296484, .sha256 = "1cb9f738514f628277110668093d8126387342af72dcf2cfff29f58e986af870" },
    .{ .path = "CDROM/280_GAME/ALL.BIN", .lba = 122103, .bytes = 4974, .sha256 = "f7e5bdd15858f4072cbd02315646fe3b9add5307aded93cea77776149ac80e43" },
    .{ .path = "CDROM/280_GAME/DOGU.BIN", .lba = 122126, .bytes = 5888, .sha256 = "944b50b9a50b8d5cc895d71dfdd87af3231ec9a7f2f7cfe3a692899099539223" },
};
pub const Actor = struct {
    cid: u8,
    level: u8,
    experience: u16,
    current_hp: u16,
    max_hp: u16,
    current_mp: [4]u4,
    max_mp: [4]u4,
    stats: [7]u8,
    weapon_level: u8,
    weapon_rune: u8,
    body_runes: [3]u8,
    armor: [3]u8,
    held: [3]Held,
    ko_tally: u16,
    // Native tag class is independent of registered PLAY role and membership.
    field_class: u2,
    temperament: u4,

    /// Reconstitute the meaningful original VARIA record in file byte order;
    /// the two unassigned bytes +1/+33 are verified zero by the producer.
    fn raw(self: Actor) [36]u8 {
        var b: [36]u8 = @splat(0);
        b[0] = self.level;
        std.mem.writeInt(u16, b[2..4], self.experience, .little);
        std.mem.writeInt(u16, b[4..6], self.current_hp, .little);
        std.mem.writeInt(u16, b[6..8], self.max_hp, .little);
        for (self.current_mp, self.max_mp, b[8..12]) |c, m, *p| p.* = (@as(u8, c) << 4) | m;
        b[12..19].* = self.stats;
        b[19] = self.weapon_level;
        b[20] = self.weapon_rune;
        b[21..24].* = self.body_runes;
        b[24..27].* = self.armor;
        for (self.held, 0..) |p, i| b[27 + 2 * i ..][0..2].* = .{ p.item, p.item_type };
        std.mem.writeInt(u16, b[34..36], self.ko_tally, .little);
        return b;
    }
};
pub const Packet = struct {
    schema: []const u8,
    source: [3]Source,
    executable_sha256: []const u8,
    shared_seed_sha256: []const u8,
    moment: enum { named_new_game_initialization },
    // Optional for the previous packet schema. Absence is not a name lease.
    name_copy: ?names.Claim = null,
    title_name_input: ?name_input.Profile = null, // absent from earlier packages; not an executed title return
    level_growth: ?growth.Rules = null,
    random_origin: ?random.Source = null, // algorithm, not a clock/seed
    active_mask: u8,
    physical_slots: [8]u8,
    // The 30 shared slots are distinct from the three held pairs per actor.
    bag: Bag,
    actors: []const Actor,
    pub fn actor(p: *const Packet, cid: u8) ?*const Actor {
        if (cid == 0 or cid >= p.actors.len or p.actors[cid].cid != cid or p.actors[cid].level == 0) return null;
        return &p.actors[cid];
    }
    pub fn occupant(p: *const Packet, slot: u3) ?*const Actor {
        return if ((p.active_mask >> slot) & 1 == 0) null else p.actor(p.physical_slots[slot]);
    }
    /// Resolve cold values through the stamped native catalogue, not by
    /// label, slot class, or arithmetic on IDs. A body rune with bit7 set
    /// is not treated as an active rune by 800CE460.
    pub fn heldItem(cat: *const items.Packet, h: Held) ?*const items.Row {
        return if (h.item == 0) null else cat.named((h.item_type >> 4) & 7, h.item);
    }
    pub fn bodyRune(cat: *const items.Packet, raw: u8) ?*const items.Row {
        return if (raw == 0 or raw & 0x80 != 0) null else cat.named(2, raw);
    }

    pub fn verifySource(p: *const Packet) !void {
        if (!equal(p.schema, schema) or !equal(p.executable_sha256, roster.retail_exe)) return error.WrongS2InitialParty;
        for (p.source, originals) |s, o| if (!equal(s.path, o.path) or s.lba != o.lba or s.bytes != o.bytes or !equal(s.sha256, o.sha256)) return error.S2InitialPartySourceMismatch;
        if (p.actors.len != 85 or p.active_mask != 1 or !std.meta.eql(p.physical_slots, [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 })) return error.InvalidS2ColdSlots;
        var records = Sha.init(.{});
        var classes = Sha.init(.{});
        for (p.actors, 0..) |r, i| {
            if (r.cid != i) return error.InvalidS2ColdSlots;
            records.update(&r.raw());
            classes.update(&.{ r.field_class, r.temperament });
        }
        if (!equal(&std.fmt.bytesToHex(records.finalResult(), .lower), "c7b2eb24c81ce821700f24b933b4ac657272cbd7e60b00e1fd089b9aead11f6b") or
            !equal(&std.fmt.bytesToHex(classes.finalResult(), .lower), "61fbba598d6b85cb369d708b6567eb41a7f4e33adec8029d56801bcdd7bf3ce9")) return error.S2ColdActorMismatch;
        if (p.name_copy) |copy| try copy.validate();
        if (p.title_name_input) |*keys| {
            if (p.name_copy == null) return error.UnboundS2TitleNameAliases;
            try keys.validate();
        }
        if (p.level_growth) |*rates| try rates.validate();
        if (p.random_origin) |s| {
            try s.validate();
            if (p.level_growth == null) return error.UnrecognizedS2RandomOrigin;
        }
        try p.bag.validate();
        var ordered: [60]u8 = @splat(0);
        for (p.bag.slots, 0..) |slot, i| if (slot) |v| {
            ordered[i * 2 ..][0..2].* = .{ v.item, v.item_type };
        };
        if (!equal(&roster.sha(&ordered), "de0602513f9a6362d0274980c6e98735a71a16d99e170f9704e5a8b55f3f3c5e")) return error.S2ColdBagMismatch;
    }
    pub fn bind(p: *const Packet, identities: *const roster.Packet, catalogue: *const items.Packet) !void {
        return p.bindInner(identities, catalogue, false);
    }
    fn bindInner(p: *const Packet, identities: *const roster.Packet, catalogue: *const items.Packet, allow_modified: bool) !void {
        if (p.name_copy) |copy| try copy.bind(identities);
        const dogu = catalogue.banks[0].source;
        if (!allow_modified) {
            if (!equal(p.executable_sha256, identities.executable_sha256) or !equal(p.executable_sha256, catalogue.executable_sha256) or !equal(dogu.sha256, p.source[2].sha256) or dogu.lba != p.source[2].lba) return error.S2ColdCatalogueMismatch;
        }
        for (p.actors) |r| {
            const role = identities.bank(.active, r.cid); // named registration, NOT the initial party
            if ((role != null) != (p.actor(r.cid) != null)) return error.S2ColdIdentityMismatch;
            if (role == null) continue;
            if ((identities.nameRow(r.cid) orelse return error.S2ColdIdentityMismatch).len == 0) return error.S2ColdIdentityMismatch;
            for (r.armor) |id| if (id != 0 and catalogue.named(1, id) == null) return error.S2ColdCatalogueMismatch;
            if (r.weapon_rune != 0 and catalogue.named(2, r.weapon_rune) == null) return error.S2ColdCatalogueMismatch;
            for (r.body_runes) |id| if (id != 0 and bodyRune(catalogue, id) == null) return error.S2ColdCatalogueMismatch;
            for (r.held) |h| if (h.item != 0 and heldItem(catalogue, h) == null) return error.S2ColdCatalogueMismatch;
        }
        for (p.bag.slots) |v| if (v) |h| {
            if (heldItem(catalogue, h) == null) return error.S2ColdCatalogueMismatch;
        };
    }
    /// Only values represented by the existing new_game.Hero are shared.
    /// Current native gear and bag are deliberately not S1 inventory rows.
    pub fn checkProjection(p: *const Packet, shared: anytype) !void {
        const r = p.occupant(0) orelse return error.InvalidS2ColdSlots;
        const h = shared.hero;
        const s = h.base_stats;
        if (h.level != r.level or h.experience != r.experience or h.weapon_level != r.weapon_level or h.member.hp != r.current_hp or h.member.max_hp != r.max_hp or h.member.status != .healthy or !equal(h.member.id, "hero") or
            !std.meta.eql(r.stats, [7]u8{ s.power, s.magic, s.skill, s.defense, s.magic_defense, s.speed, s.luck })) return error.S2SharedHeroMismatch;
        for (h.member.rune_charges, h.member.max_rune_charges, r.current_mp, r.max_mp) |c, m, x, y| if (c != x or m != y) return error.S2SharedHeroMismatch;
        if (h.rune != null or h.runes.head != null or h.runes.right_hand != null or h.runes.left_hand != null or h.equipped.head != null or h.equipped.body != null or h.equipped.shield != null or h.equipped.accessory_one != null or h.equipped.accessory_two != null) return error.S2SharedHeroMismatch;
        for (h.member.inventory.slots) |v| if (v != null) return error.S2SharedHeroMismatch;
    }
    pub fn verifySourceRegional(p: *const Packet) !void {
        if (!equal(p.schema, schema) or p.moment != .named_new_game_initialization or p.actors.len != 85) return error.InvalidS2InitialParty;
        if (p.occupant(0) == null) return error.InvalidS2ColdSlots;
        try p.bag.validate();
    }
};
pub fn load(a: std.mem.Allocator, bytes: []const u8, expected: []const u8, seed: []const u8, identities: *const roster.Packet, cat: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, bytes, expected, seed, identities, cat, false, false);
}
pub fn loadRegional(a: std.mem.Allocator, bytes: []const u8, expected: []const u8, seed: []const u8, identities: *const roster.Packet, cat: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, bytes, expected, seed, identities, cat, true, false);
}
pub fn loadModified(a: std.mem.Allocator, bytes: []const u8, identities: *const roster.Packet, cat: *const items.Packet) !zon.Parsed(Packet) {
    return loadInner(a, bytes, "", "", identities, cat, true, true);
}
fn loadInner(a: std.mem.Allocator, bytes: []const u8, expected: []const u8, seed: []const u8, identities: *const roster.Packet, cat: *const items.Packet, regional: bool, allow_modified: bool) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes or (!allow_modified and !equal(&roster.sha(bytes), expected))) return error.InvalidS2InitialPartyHash;
    const r = try zon.parseWire(Packet, a, bytes, .{});
    errdefer r.deinit();
    if (!allow_modified and !equal(r.value.shared_seed_sha256, seed)) return error.S2SharedHeroMismatch;
    if (regional) try r.value.verifySourceRegional() else try r.value.verifySource();
    try r.value.bindInner(identities, cat, allow_modified);
    return r;
}
