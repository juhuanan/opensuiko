//! Clinical test, not a room/round replay. Load a normal compiled battle
//! package and original cold actor/equipment records. The fresh Riou/Jowy
//! formation is a controlled numerical input; neither actor is asserted
//! to have travelled to VC02 or VI03 with these levels or equipment.
const std = @import("std");
const battle = @import("battle");
const forms = @import("s2_ordinary_formations");
const phy = forms.strike;
const io = std.testing.io;
const A = std.mem.Allocator;

fn dir(a: A, key: []const u8) !std.Io.Dir {
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    return std.Io.Dir.cwd().openDir(io, path, .{});
}

fn original(a: A, d: std.Io.Dir, name: []const u8, digest: []const u8) ![]const u8 {
    const s = try d.readFileAlloc(io, name, a, .limited(64 * 1024));
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(s, &hash, .{});
    if (!std.mem.eql(u8, digest, &std.fmt.bytesToHex(hash, .lower))) return error.UnexpectedOriginalActorSource;
    return s;
}

const Sources = struct {
    all: []const u8,
    weapons: []const u8,
    armor: [105]phy.stats.Armor,
    fn read(a: A, d: std.Io.Dir) !Sources {
        var out: Sources = .{
            .all = try original(a, d, "ALL.BIN", "f7e5bdd15858f4072cbd02315646fe3b9add5307aded93cea77776149ac80e43"),
            .weapons = try original(a, d, "ARMSD.BIN", "de27c6c9851d51b6d4e2f00ddd18602189b39ff098c2b94736ef738b75654315"),
            .armor = undefined,
        };
        const b = try original(a, d, "BOGU.BIN", "411f5197643d775ed079b2fc08d13492b40bcc2015349f495efb8f91aa5816cd");
        for (&out.armor, 0..) |*row, i| {
            const r = b[i * 76 ..][0..76];
            row[0] = @bitCast(r[55]);
            for (row[1..], r[60..67]) |*effect, byte| effect.* = @bitCast(byte);
        }
        return out;
    }
    fn human(s: *const Sources, cid: u8, pos: u8, guard: bool) !forms.PartyTarget {
        // Original BOOT loads ALL.BIN at +80F4; VARIA begins at +886E.
        const r = s.all[0x77a + 36 * @as(usize, cid) ..][0..36];
        var v: phy.target.Actor = .{ .formation_slot = pos, .status = if (guard) 0x08000000 else 0, .runes = r[21..24].*, .armor = r[24..27].*, .accessories = undefined };
        for (&v.accessories, 0..) |*h, i| h.* = .{ .item = r[27 + 2 * i], .item_type = r[28 + 2 * i] };
        const class: u2 = @truncate(s.weapons[66 * @as(usize, cid) + 63] >> 4);
        return .{ .cid = cid, .hp = std.mem.readInt(u16, r[4..6], .little), .max_hp = std.mem.readInt(u16, r[6..8], .little), .defender = try phy.Defender.fromCurrent(v, r[12..19].*, &s.armor, class, r[20], 0) };
    }
};
const Expected = struct {
    region: u8,
    area: u8,
    selector: u8,
    descriptor: u32,
    formation: u32,
    physical: u8,
    compact: u8,
    local: u8,
    profile: u32,
    max: u16,
    luck: u16,
    seed: u32,
    target: u8,
    amount: ?u16,
    result_hp: u16 = 0,
    final_word: u32,
};
fn runCase(c: forms.Catalog, party: []const forms.PartyTarget, e: Expected) !void {
    const b = c.findDiagnostic(e.region, e.area, e.selector) orelse return error.MissingOriginalEncounter;
    var stream: battle.systems.Draws = .{ .bios_state = e.seed };
    // Keep the genuine original weighted selection draw in the same stream.
    const n = try b.encounter.ordinalForDraw(try stream.next());
    try std.testing.expectEqual(@as(u8, 1), n);
    const pick = .{ .descriptor = e.descriptor, .formation = @as(?u32, e.formation), .ordinal = n };
    const ref = try b.actorForPick(pick, e.physical);
    try std.testing.expectEqualDeep(forms.EnemyRef{ .region = e.region, .area = e.area, .selector = e.selector, .descriptor = e.descriptor, .ordinal = 1, .formation = e.formation, .physical = e.physical, .compact = e.compact, .local_id = e.local, .profile = e.profile }, ref);
    var source: forms.ActiveEnemy = .{ .ref = ref, .hp = e.max, .status = 0, .effective_luck = e.luck, .slot_zero_uses = 0x80 };
    var counts: phy.target.Round = .{};
    const before = stream;
    // A real ordinary action needs a live use byte, not just a decoded move.
    source.slot_zero_uses = null;
    try std.testing.expectError(error.UnboundS2MoveUses, b.measureEnemyAction(source, party, &counts, &stream));
    source.slot_zero_uses = 0x80;
    source.ref.profile += 4;
    try std.testing.expectError(error.StaleS2EnemyActor, b.measureEnemyAction(source, party, &counts, &stream));
    source.ref = ref;
    try std.testing.expectEqualDeep(before, stream);
    const out = try b.measureEnemyAction(source, party, &counts, &stream);
    try std.testing.expectEqualDeep(ref, out.issuer);
    try std.testing.expectEqual(e.target, out.target);
    try std.testing.expectEqual(party[e.target].cid, out.target_cid);
    if (e.amount) |amount| {
        try std.testing.expectEqual(amount, out.contact.hit.damage);
        try std.testing.expect(!out.contact.hit.critical);
        if (e.result_hp == 0) {
            try std.testing.expect(out.hp_branch.? == .knockout);
        } else try std.testing.expectEqual(e.result_hp, out.hp_branch.?.surviving.hp);
    } else try std.testing.expect(out.contact == .miss and out.hp_branch == null);
    try std.testing.expectEqual(if (e.amount != null) @as(usize, 7) else @as(usize, 6), stream.cursor);
    try std.testing.expectEqual(@as(?u32, e.final_word), stream.bios_state);
    for (counts.times_targeted, 0..) |v, i| try std.testing.expectEqual(@as(u8, @intFromBool(i == e.target)), v);
}

test "native ordinary enemy contact: three original formations and genuine actor gear" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = try dir(a, "SUIKODEN_TEST_S2_FIELD_FORMATIONS");
    defer d.close(io);
    var banks = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer banks.close(io);
    const bytes = try d.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024));
    var parsed = try battle.load(std.testing.allocator, bytes);
    defer parsed.deinit();
    const c = parsed.value.s2_ordinary_formations orelse return error.MissingOriginalEncounter;
    const s = try Sources.read(a, banks);
    const people = [_]forms.PartyTarget{ try s.human(1, 1, false), try s.human(80, 2, true) };
    try std.testing.expectEqual([2]u16{ 24, 20 }, [2]u16{ people[0].hp, people[1].hp });
    try std.testing.expectEqual([2]u16{ 20, 18 }, [2]u16{ people[0].defender.defense.?, people[1].defender.defense.? });
    try std.testing.expectEqual([2]u16{ 14, 14 }, [2]u16{ people[0].defender.evasion.?, people[1].defender.evasion.? });
    var camp: Expected = .{ .region = 0, .area = 0, .selector = 2, .descriptor = 0x35bb0, .formation = 0x35e10, .physical = 1, .compact = 1, .local = 2, .profile = 0x42d10, .max = 15, .luck = 18, .seed = 0, .target = 0, .amount = 2, .result_hp = 22, .final_word = 0x3ead62fb };
    try runCase(c, &people, camp);
    camp.seed = 1;
    camp.amount = null;
    camp.final_word = 0x95fb7483;
    try runCase(c, &people, camp);
    camp.seed = 4;
    camp.target = 1;
    camp.amount = 0;
    camp.result_hp = 20;
    camp.final_word = 0xab82af0f;
    try runCase(c, &people, camp);
    try runCase(c, &people, .{ .region = 2, .area = 1, .selector = 1, .descriptor = 0x37cd4, .formation = 0x37f44, .physical = 2, .compact = 1, .local = 3, .profile = 0x4690c, .max = 100, .luck = 35, .seed = 0, .target = 0, .amount = 66, .final_word = 0x3ead62fb });
    try runCase(c, &people, .{ .region = 8, .area = 2, .selector = 1, .descriptor = 0x219dc, .formation = 0x21c40, .physical = 5, .compact = 4, .local = 1, .profile = 0x2aa24, .max = 410, .luck = 79, .seed = 2, .target = 1, .amount = 150, .final_word = 0x75180905 });
    // Missing/held original ordinals can't be queried via compact/physical alias.
    const vc = c.findDiagnostic(2, 1, 1).?;
    try std.testing.expectError(error.UnboundS2SelectedVariant, vc.actorAt(4, 2));
    try std.testing.expectError(error.UnknownS2PhysicalEnemy, vc.actorAt(1, 1));
    try std.testing.expectError(error.StaleS2Formation, vc.actorForPick(.{ .descriptor = @as(u32, 0x37cd4), .ordinal = @as(u8, 1), .formation = @as(?u32, 0x21c40) }, 2));
    // The measured KO never settles or writes the field party.
    try std.testing.expectEqual([2]u16{ 24, 20 }, [2]u16{ people[0].hp, people[1].hp });
}
