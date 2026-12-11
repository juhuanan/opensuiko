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

fn armedHuman(s: *const Sources, power: []const u8, cid: u8, position: u8) !forms.PartyTarget {
    var m = try s.human(cid, position, false);
    const variable = s.all[0x77a + 36 * @as(usize, cid) ..][0..36];
    const w = s.weapons[66 * @as(usize, cid) ..][0..66];
    const curve = w[64] & 31;
    if (curve == 0) return error.UnboundS2CommandWeapon;
    // SLUS 8007467C: selected curve is one based; level 1 starts one
    // byte after its 17-byte row origin in the BOOT-loaded power table.
    const start: usize = 60 + 17 * (@as(usize, curve) - 1);
    const weapon: phy.stats.Weapon = .{ .cid = cid, .class = @truncate(w[63] >> 4), .power = power[start..][0..16].* };
    m.defender = try phy.Defender.armed(cid, m.defender.actor, variable[12..19].*, &s.armor, weapon, variable[19], variable[20], 0);
    return m;
}

const FightSample = struct {
    bound: forms.Bound,
    count: usize,
    live: [6]forms.Opponent = undefined,
    cursor: battle.systems.Draws,
    issue: u64 = 1,
    fn init(c: forms.Catalog, region: u8, area: u8, selector: u8, seed: u32) !FightSample {
        const b = c.findDiagnostic(region, area, selector) orelse return error.MissingOriginalEncounter;
        var out = FightSample{ .bound = b, .count = 0, .cursor = .{ .bios_state = seed } };
        const n = try b.encounter.ordinalForDraw(try out.cursor.next());
        const v = try b.encounter.at(n);
        for (v.slots, 0..) |slot, physical| if (slot) |s| {
            const e = b.area.enemies[s.profile];
            const ref = try b.actorForPick(.{ .descriptor = b.encounter.source_offset, .ordinal = n, .formation = @as(?u32, v.source_offset) }, @intCast(physical));
            // First round unmodified stats, original physical+1 position,
            // enemy targeting counts cleared by FST 8003F6D0. No scheduler claim.
            out.live[out.count] = .{ .ref = ref, .position = @intCast(physical + 1), .hp = e.max_hp, .status = 0, .effective = .{ .defense = e.stats[2], .evasion = e.stats[4], .speed = e.stats[5] }, .times_targeted = 0 };
            out.count += 1;
        };
        return out;
    }
    fn frame(f: *FightSample, actor: forms.PartySlot) forms.ActionFrame {
        return .{ .attempt = f, .random_owner = &f.cursor, .generation = 1, .issue = f.issue, .actor = actor };
    }
    fn command(f: *FightSample, party: []const forms.PartyTarget, issuer: u8, which: u8) forms.AttackCommand {
        return .{ .frame = f.frame(.{ .compact = issuer, .cid = party[issuer].cid }), .command = 0, .raw_target = @intCast(party.len + which), .target = f.live[which].ref };
    }
    fn step(f: *FightSample, p: []const forms.PartyTarget, pending: *?forms.AttackCommand, scheduled: forms.PartySlot) !forms.AttackResult {
        return f.bound.resolvePlayerAttack(pending, f.frame(scheduled), p, f.live[0..f.count], &f.cursor);
    }
};

test "native ordinary player Attack: genuine formation, ordered credit and immediate enemy response" {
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
    const powers = try original(a, banks, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    var people = [_]forms.PartyTarget{ try armedHuman(&s, powers, 1, 1), try armedHuman(&s, powers, 80, 2) };
    try std.testing.expectEqual([2]u16{ 18, 18 }, [2]u16{ people[0].defender.offense.?.attack, people[1].defender.offense.?.attack });
    const riou = forms.PartySlot{ .compact = 0, .cid = 1 };
    const jowy = forms.PartySlot{ .compact = 1, .cid = 80 };

    // Jowy strikes the THIRD compact enemy; it shares its authored profile
    // with compact 0. Killer byte is compact party 1, not CID80 or target2.
    var camp = try FightSample.init(c, 0, 0, 2, 0);
    const issued = camp.command(&people, 1, 2);
    var pending: ?forms.AttackCommand = issued;
    const before = camp.cursor;
    var copied_cursor = before;
    try std.testing.expectError(error.StaleS2ActionFrame, camp.bound.resolvePlayerAttack(&pending, camp.frame(jowy), &people, camp.live[0..camp.count], &copied_cursor));
    try std.testing.expectEqualDeep(before, copied_cursor);
    pending.?.frame.generation += 1;
    try std.testing.expectError(error.StaleS2ActionFrame, camp.step(&people, &pending, jowy));
    pending = issued;
    pending.?.frame.attempt = &people;
    try std.testing.expectError(error.StaleS2ActionFrame, camp.step(&people, &pending, jowy));
    pending = issued;
    camp.issue += 1;
    try std.testing.expectError(error.StaleS2ActionFrame, camp.step(&people, &pending, jowy));
    camp.issue -= 1;

    try std.testing.expectError(error.WrongS2CommandFrame, camp.step(&people, &pending, riou));
    pending.?.command = 1;
    try std.testing.expectError(error.WrongS2CommandFrame, camp.step(&people, &pending, jowy));
    pending = camp.command(&people, 1, 3); // physical 4 is rear, class 1 cannot reach
    try std.testing.expectError(error.UnboundS2CommandReach, camp.step(&people, &pending, jowy));
    pending = issued;
    pending.?.raw_target -= 1;
    try std.testing.expectError(error.UnboundS2CommandTarget, camp.step(&people, &pending, jowy));
    pending = issued;
    const saved = camp.live[2];
    camp.live[2].ref = camp.live[0].ref;
    try std.testing.expectError(error.UnboundS2CommandTarget, camp.step(&people, &pending, jowy));
    camp.live[2] = saved;
    const other = camp.live[0];
    camp.live[0].effective = null;
    try std.testing.expectError(error.MissingS2EffectiveStats, camp.step(&people, &pending, jowy));
    camp.live[0] = other;
    camp.live[0].effective.?.speed += 1;
    try std.testing.expectError(error.UnboundS2OrdinaryEnemyState, camp.step(&people, &pending, jowy));
    camp.live[0] = other;
    const original_offense = people[1].defender.offense;
    people[1].defender.offense = null;
    try std.testing.expectError(error.MissingS2EffectiveStats, camp.step(&people, &pending, jowy));
    people[1].defender.offense = original_offense;
    people[1].defender.actor.runes[0] = 82;
    try std.testing.expectError(error.UnboundS2PlayerEffects, camp.step(&people, &pending, jowy));
    people[1].defender.actor.runes[0] = 0;
    // Valid current gear/stat could need a chained command. Even after the
    // hit roll, this unfinished branch cannot commit the proposal.
    people[1].defender.offense.?.speed = 100;
    try std.testing.expectError(error.UnboundS2PlayerChain, camp.step(&people, &pending, jowy));
    people[1].defender.offense = original_offense;
    try std.testing.expectEqualDeep(issued, pending.?);
    try std.testing.expectEqualDeep(before, camp.cursor);
    const k = try camp.step(&people, &pending, jowy);
    try std.testing.expectEqual(jowy, k.frame.actor);
    try std.testing.expect(k.frame.attempt == @as(*const anyopaque, @ptrCast(&camp)) and k.draw_begin == 1 and k.draw_end == 4);
    try std.testing.expect(k.target.physical == 2 and k.target.compact == 2 and k.target.profile == 0x3e528 and k.target.formation == 0x35e10);
    try std.testing.expect(k.targeted_after == 1 and k.contact.hit.damage == 15 and !k.contact.hit.critical and k.contact.hit.remaining_hp == 0 and k.contact.hit.status_after == 0x00800000);
    try std.testing.expect(k.defeat.?.killer == 1 and k.defeat.?.local_enemy_id == 1 and k.counter_hp == null);
    try std.testing.expectEqual(@as(?u32, 0xd6651c2c), camp.cursor.bios_state);
    try std.testing.expectEqual(@as(usize, 4), camp.cursor.cursor);
    const after = camp.cursor;
    try std.testing.expectError(error.NoS2AttackCommand, camp.step(&people, &pending, jowy));
    try std.testing.expectEqualDeep(after, camp.cursor);

    // In this other legal VA01 roll the same foe counters for two:
    // no party KO, no enemy KO and no hit/critical roll on the counter itself.
    var reply = try FightSample.init(c, 0, 0, 2, 12);
    pending = reply.command(&people, 1, 2);
    const nonlethal = try reply.step(&people, &pending, jowy);
    try std.testing.expect(nonlethal.contact.enemy_counter == 2 and nonlethal.counter_hp.?.surviving.hp == 18 and
        nonlethal.defeat == null and nonlethal.draw_end == 3 and reply.cursor.bios_state == 0xace9005b);

    // VC02 ordinal1 of SIX original weights. Riou's first critical sets
    // stagger 7 on the surviving enemy. On a second issued action, given
    // those actual numerical outputs, an unsuccessful hit is a plain evade:
    // no enemy-counter variation draw, no KO/HP change. No menu/clock claim.
    var vc = try FightSample.init(c, 2, 1, 1, 724);
    try std.testing.expectEqual(@as(usize, 6), vc.bound.encounter.weightCount());
    pending = vc.command(&people, 0, 1);
    const h = try vc.step(&people, &pending, riou);
    try std.testing.expect(h.target.formation == 0x37f44 and h.target.physical == 2 and h.target.profile == 0x4690c and h.target.local_id == 3);
    try std.testing.expect(h.contact.hit.critical and h.contact.hit.damage == 3 and h.contact.hit.remaining_hp == 97 and h.contact.hit.set_stagger_turns == 1 and h.defeat == null);
    try std.testing.expectEqual(@as(?u32, 0x00c47840), vc.cursor.bios_state);
    vc.live[1].hp = h.contact.hit.remaining_hp;
    vc.live[1].status = h.contact.hit.status_after;
    vc.live[1].times_targeted = h.targeted_after;
    vc.issue += 1;
    pending = vc.command(&people, 0, 1);
    const evade = try vc.step(&people, &pending, riou);
    try std.testing.expect(evade.contact == .evaded and evade.counter_hp == null and evade.defeat == null and evade.targeted_after == 2);
    try std.testing.expectEqual(@as(?u32, 0x71cae379), vc.cursor.bios_state);
    try std.testing.expectEqual(@as(usize, 5), vc.cursor.cursor);
    // New attempt starts from its own explicit legal cursor; formation
    // VC02/1/ordinal4 is held, never rerolled to our usable VC02 sibling.
    try std.testing.expectError(error.UnboundS2SelectedVariant, FightSample.init(c, 2, 1, 1, 1));

    // Same ordinary primitive in the five-actor VI03 formation. The missed
    // Jowy command costs one hit roll and one immediate BASE enemy ATK roll.
    // The party HP writer classifies the lethal counter, NOT an enemy defeat.
    var vi = try FightSample.init(c, 8, 2, 1, 0);
    try std.testing.expectEqual(@as(usize, 5), vi.count);
    pending = vi.command(&people, 1, 0);
    const response = try vi.step(&people, &pending, jowy);
    try std.testing.expect(response.target.formation == 0x21c40 and response.target.profile == 0x2aa24 and response.target.local_id == 1);
    try std.testing.expect(response.contact.enemy_counter == 295 and response.counter_hp.? == .knockout and response.defeat == null);
    try std.testing.expectEqual(@as(?u32, 0xa70427df), vi.cursor.bios_state);
    try std.testing.expectEqual(@as(usize, 3), vi.cursor.cursor);
    // No fake live battle start, field HP change or outcome settlement.
    try std.testing.expectEqual([2]u16{ 24, 20 }, [2]u16{ people[0].hp, people[1].hp });
}
