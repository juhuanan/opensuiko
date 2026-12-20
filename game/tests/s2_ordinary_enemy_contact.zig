//! Clinical test, not a room/round replay. Load a normal compiled battle
//! package and original cold actor/equipment records. The fresh Riou/Jowy
//! formation is a controlled numerical input; neither actor is asserted
//! to have travelled to VC02 or VI03 with these levels or equipment.
const std = @import("std");
const battle = @import("battle");
const s2_research = @import("s2_research/root.zig");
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
    const s = try d.readFileAlloc(io, name, a, .limited(256 * 1024));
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
        return .{ .cid = cid, .level = r[0], .hp = std.mem.readInt(u16, r[4..6], .little), .max_hp = std.mem.readInt(u16, r[6..8], .little), .defender = try phy.Defender.fromCurrent(v, r[12..19].*, &s.armor, class, r[20], 0) };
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

const acts = forms.actions;

fn prepareList(list: *acts.Actions, sample: *FightSample, choices: [2]?u8, people: [2]forms.PartyTarget, all: []const u8, fst: []const u8, omit_rates: bool) !void {
    return prepareListForVisit(list, sample, choices, people, all, fst, omit_rates, 19, null);
}

fn prepareListForVisit(list: *acts.Actions, sample: *FightSample, choices: [2]?u8, people: [2]forms.PartyTarget, all: []const u8, fst: []const u8, omit_rates: bool, visit: u64, side_defense_turns: ?i8) !void {
    var p: [2]acts.Input = undefined;
    // Verified normal FST actor-type lookup: BOOT KOTEI tag high nibble;
    // FST's original signed lui/addiu at 4D000 points to its six rate rows.
    const hi = std.mem.readInt(u32, fst[0x22000..][0..4], .little);
    const lo = std.mem.readInt(u32, fst[0x22004..][0..4], .little);
    if (hi >> 16 != 0x3c03 or lo >> 16 != 0x2463) return error.WrongBattleProgram;
    const table: usize = @intCast((@as(i64, hi & 65535) << 16) + @as(i16, @bitCast(@as(u16, @truncate(lo)))) - 0x8002b000);
    for (&p, people, choices) |*input, person, choice| {
        const role = all[0x100 + @as(usize, person.cid) * 18 + 17] >> 4;
        if (role >= 6) return error.WrongBattleProgram;
        input.* = .{ .member = person, .chosen = if (choice) |j| .{ .attack = sample.live[j].ref } else .defend, .round_flags = 0, .rates = if (omit_rates) null else .{ .cid = person.cid, .base = fst[table + 12 + role], .scale = fst[table + 18 + role] } };
    }
    var active: [6]forms.ActiveEnemy = undefined;
    const b = sample.bound;
    const first = sample.live[0].ref;
    const v = try b.encounter.at(first.ordinal);
    for (active[0..sample.count], sample.live[0..sample.count]) |*dst, e| {
        const profile = b.area.enemies[v.slots[e.ref.physical].?.profile];
        // FST 3A69C initializes this already-certified unlimited slot to 80.
        dst.* = .{ .ref = e.ref, .hp = e.hp, .status = e.status, .effective_luck = profile.stats[6], .slot_zero_uses = 0x80 };
    }
    try list.start(visit, b, .{ .ordinal = first.ordinal, .descriptor = first.descriptor, .formation = @as(?u32, first.formation) }, &p, active[0..sample.count], .{ .special_round = false, .prioritize_party = false, .party_defense_turns = side_defense_turns }, &sample.cursor);
}

test "one ordinary numbered action list owns current HP, physical KOs and working status across unlike original formations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var package = try dir(a, "SUIKODEN_TEST_S2_FIELD_FORMATIONS");
    defer package.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var programs = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer programs.close(io);
    var parsed = try battle.load(std.testing.allocator, try package.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer parsed.deinit();
    const catalog = parsed.value.s2_ordinary_formations orelse return error.MissingOriginalEncounter;
    const s = try Sources.read(a, actors);
    const powers = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, programs, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const people = [2]forms.PartyTarget{ try armedHuman(&s, powers, 1, 1), try armedHuman(&s, powers, 80, 2) };

    // No assumed enemy sequence: actual speeds reroll all pending foes,
    // even the speed-6 rear. Stable party tie means Riou first, then Jowy.
    var camp = try FightSample.init(catalog, 0, 0, 2, 1);
    var list: acts.Actions = .{};
    try prepareList(&list, &camp, .{ 2, 1 }, people, s.all, fst, false);
    const first = try list.ticket();
    var cloned_list = list;
    try std.testing.expectError(error.StaleS2ActionFrame, cloned_list.step(first, &camp.cursor));
    var other_stream = camp.cursor;
    try std.testing.expectError(error.StaleS2ActionFrame, list.step(first, &other_stream));
    const initial = camp.cursor;
    _ = try camp.cursor.next();
    try std.testing.expectError(error.StaleS2ActionFrame, list.step(first, &camp.cursor));
    camp.cursor = initial;
    const k = (try list.step(first, &camp.cursor)).?;
    try std.testing.expect(std.meta.eql(k.origin, first));
    try std.testing.expect(k.issuer == 0 and k.target == 4 and k.affected == 4 and k.kind == .hit and k.amount == 19 and
        k.before.hp == 15 and k.after.hp == 0 and k.after.status == 0x800000 and k.defeat.?.enemy.physical == 2 and
        k.defeat.?.enemy.local_id == 1 and k.defeat.?.killer == 0 and k.draws.from == 1 and k.draws.to == 8);
    try std.testing.expect(list.enemy_turns[2].turn.stopped and list.enemy_turns[2].turn.used == 0 and list.enemies[2].times_targeted == 1);
    try std.testing.expectError(error.StaleS2ActionFrame, list.step(first, &camp.cursor));
    try std.testing.expect(list.records().len == 1 and camp.cursor.bios_state == 0x9cfbae39);
    const j = (try list.step(try list.ticket(), &camp.cursor)).?;
    try std.testing.expect(j.issuer == 1 and j.target == 3 and j.amount == 15 and j.defeat.?.enemy.physical == 1 and j.defeat.?.enemy.local_id == 2 and j.defeat.?.killer == 1 and
        j.draws.from == 8 and j.draws.to == 14 and camp.cursor.bios_state == 0xaf1cf0fb);
    // The dead front and live rear trade *position* only. Neither receives
    // a second KO, and the eventual rear command still belongs to raw ID5.
    try std.testing.expect(list.enemies[1].position == 5 and list.enemies[3].position == 2 and list.enemies[3].ref.physical == 4 and list.enemies[3].ref.profile == 0x40154);
    const e = (try list.step(try list.ticket(), &camp.cursor)).?;
    try std.testing.expect(e.issuer == 2 and e.target == 0 and e.affected == 0 and e.kind == .hit and e.amount == 3 and e.after.hp == 21 and
        list.people[0].hp == 21 and list.meters[0] == 16 and e.draws.from == 14 and e.draws.to == 22 and camp.cursor.bios_state == 0x93728473);
    const rear = (try list.step(try list.ticket(), &camp.cursor)).?;
    try std.testing.expect(rear.issuer == 5 and rear.target == 1 and rear.kind == .miss and rear.before.hp == 20 and rear.after.hp == 20 and rear.defeat == null and
        list.targets.times_targeted[0] == 1 and list.targets.times_targeted[1] == 1 and rear.draws.to == 27 and camp.cursor.bios_state == 0x42877e5c);
    try std.testing.expect((try list.step(try list.ticket(), &camp.cursor)) == null);
    try std.testing.expect(list.phase == .list_exhausted and list.records().len == 4 and list.enemies[0].hp == 15 and list.enemies[3].hp == 50 and camp.cursor.cursor == 27);
    try std.testing.expectEqual(acts.Actions.Exit.next_commands, try list.disposition()); // two *actual* KOs, surviving physical foes
    // Separate classification control: 93B0 uses status, not a second HP
    // write. An ineligible surviving foe is not a kill, payout or playthrough.
    var check = list;
    check.anchor = &check;
    for (check.enemies[0..check.m]) |*foe| if (foe.hp != 0) {
        foe.status = 0x04000000;
    };
    try std.testing.expectEqual(@as(?u8, 113), (try check.disposition()).queuedProgram());
    try std.testing.expect(std.meta.eql(list.records()[0], check.records()[0]));
    try std.testing.expect(check.enemies[0].hp == 15 and check.enemies[3].hp == 50);
    check.enemies[0].status = 0;
    check.enemies[0].hp = 0;
    try std.testing.expectError(error.UnboundS2RoundDisposition, check.disposition());
    try std.testing.expectError(error.S2ActionListHeld, list.step(first, &camp.cursor));

    // An actual current port gear projection may differ from BOOT. Remove
    // Riou's helm and both held armor pieces in an in-memory actor-row copy;
    // resolve the current stats again from the real armor/weapon catalogs.
    var changed_src = s;
    const live_rows = try a.dupe(u8, s.all);
    live_rows[0x77a + 36 + 24] = 0;
    @memset(live_rows[0x77a + 36 + 29 ..][0..4], 0);
    changed_src.all = live_rows;
    const changed = [2]forms.PartyTarget{ try armedHuman(&changed_src, powers, 1, 1), people[1] };
    try std.testing.expect(changed[0].defender.defense == 14 and people[0].defender.defense == 20);
    var equipped = try FightSample.init(catalog, 0, 0, 2, 1);
    var eq: acts.Actions = .{};
    try prepareList(&eq, &equipped, .{ 2, 1 }, changed, s.all, fst, false);
    for (0..2) |_| _ = try eq.step(try eq.ticket(), &equipped.cursor);
    const changed_hit = (try eq.step(try eq.ticket(), &equipped.cursor)).?;
    try std.testing.expect(changed_hit.target == 0 and changed_hit.amount == 4 and e.amount == 3 and
        changed_hit.after.hp == changed[0].hp - changed_hit.amount);
    var unknown = people;
    unknown[0].defender.actor.armor[2] = 87;
    var unstarted: acts.Actions = .{};
    try std.testing.expectError(error.UnboundS2RoundEquipment, prepareList(&unstarted, &equipped, .{ 2, 1 }, unknown, s.all, fst, false));
    try std.testing.expect(unstarted.anchor == null);

    // The second already-issued command cannot hit the same dead compact
    // or silently substitute its identical-profile sibling. Native 41D74
    // retargeting must run first; this owner neither spends its rolls nor
    // rewrites an existing ordered KO when that branch is missing.
    var repeated = try FightSample.init(catalog, 0, 0, 2, 1);
    var retarget: acts.Actions = .{};
    try prepareList(&retarget, &repeated, .{ 2, 2 }, people, s.all, fst, false);
    _ = try retarget.step(try retarget.ticket(), &repeated.cursor);
    const unchanged = repeated.cursor;
    try std.testing.expectError(error.RequiresS2Retarget, retarget.step(try retarget.ticket(), &repeated.cursor));
    try std.testing.expectEqualDeep(unchanged, repeated.cursor);
    try std.testing.expect(retarget.records().len == 1 and retarget.enemies[0].hp == 15 and retarget.party_turns[1].turn.used == 0);

    // Two different defeated compact slots with the SAME original ID and
    // profile are not deduplicated by name, local ID or source record.
    var equal = try FightSample.init(catalog, 0, 0, 2, 1);
    var twins: acts.Actions = .{};
    try prepareList(&twins, &equal, .{ 2, 0 }, people, s.all, fst, false);
    _ = try twins.step(try twins.ticket(), &equal.cursor);
    _ = try twins.step(try twins.ticket(), &equal.cursor);
    const ks = twins.records();
    try std.testing.expect(ks[0].contact.defeat.?.enemy.profile == ks[1].contact.defeat.?.enemy.profile and ks[0].contact.defeat.?.enemy.local_id == 1 and ks[1].contact.defeat.?.enemy.local_id == 1 and
        ks[0].contact.defeat.?.enemy.compact == 2 and ks[1].contact.defeat.?.enemy.compact == 0 and ks[0].contact.defeat.?.killer == 0 and ks[1].contact.defeat.?.killer == 1);

    // Either real foreign formation wins the speed check; an actual hit
    // stops its *human* target, not an enemy slot or a victory. This is the
    // original BOOT pair used as a stress input, not the VC/VI story party.
    for ([_]struct { r: u8, area: u8, src: u32, raw: u8, who: u8, damage: u16, end: usize, word: u32 }{
        .{ .r = 2, .area = 1, .src = 0x37f44, .raw = 2, .who = 0, .damage = 56, .end = 9, .word = 0xaf5aad71 },
        .{ .r = 8, .area = 2, .src = 0x21c40, .raw = 5, .who = 1, .damage = 296, .end = 12, .word = 0x69acc4c4 },
    }) |case| {
        var other = try FightSample.init(catalog, case.r, case.area, 1, 0);
        var q: acts.Actions = .{};
        try prepareList(&q, &other, .{ 0, 0 }, people, s.all, fst, false);
        const actual = (try q.step(try q.ticket(), &other.cursor)).?;
        try std.testing.expect(q.enemies[actual.issuer - 2].ref.formation == case.src and actual.issuer == case.raw and actual.target == case.who and
            actual.amount == case.damage and actual.draws.to == case.end and other.cursor.bios_state == case.word);
        try std.testing.expect(actual.before.hp == people[case.who].hp and actual.after.hp == 0 and actual.after.status == 0x800000 and actual.defeat == null and
            q.party_turns[case.who].turn.stopped and q.party_turns[case.who].round_flags & 0x40 != 0 and q.phase == .require_knockout_observer);
        try std.testing.expectError(error.S2ActionListHeld, q.ticket());
    }
    try std.testing.expectEqual([2]u16{ 24, 20 }, [2]u16{ people[0].hp, people[1].hp });

    // Atomic even when the late meter write has to hold: both earlier kills
    // remain, but no new initiative, hit, targeting, HP, or record commits.
    var missing = try FightSample.init(catalog, 0, 0, 2, 1);
    var held: acts.Actions = .{};
    try prepareList(&held, &missing, .{ 2, 1 }, people, s.all, fst, true);
    _ = try held.step(try held.ticket(), &missing.cursor);
    _ = try held.step(try held.ticket(), &missing.cursor);
    const retry = try held.ticket();
    for (0..2) |_| try std.testing.expectError(error.MissingS2HitMeterRates, held.step(retry, &missing.cursor));
    try std.testing.expect(held.records().len == 2 and held.people[0].hp == 24 and held.targets.times_targeted[0] == 0 and
        !held.enemy_turns[0].turn.stopped and held.enemy_turns[0].turn.used == 0 and missing.cursor.cursor == 14 and missing.cursor.bios_state == 0xaf1cf0fb);
    // A natural missed enemy swing calls for a party counter. Not a generic
    // miss, not an implicit FF KO: the incomplete reverse writer holds it.
    var responding = try FightSample.init(catalog, 0, 0, 2, 77);
    var guards: acts.Actions = .{};
    try prepareList(&guards, &responding, .{ null, null }, people, s.all, fst, false);
    const untouched = responding.cursor;
    try std.testing.expectError(error.UnboundS2PartyCounter, guards.step(try guards.ticket(), &responding.cursor));
    try std.testing.expectEqualDeep(untouched, responding.cursor);
    try std.testing.expect(guards.records().len == 0 and guards.people[0].hp == 24 and guards.people[0].defender.actor.status == 0x08000000);
}

test "ordered FST party-KO check releases two real lists once, never pays a result or invents an observer" {
    var mem = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer mem.deinit();
    const a = mem.allocator();
    var current = try dir(a, "SUIKODEN_TEST_S2_KO_FORMATIONS");
    defer current.close(io);
    var previous = try dir(a, "SUIKODEN_TEST_S2_FIELD_FORMATIONS");
    defer previous.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var programs = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer programs.close(io);
    var loaded = try battle.load(std.testing.allocator, try current.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    var legacy = try battle.load(std.testing.allocator, try previous.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer legacy.deinit();
    const c = loaded.value.s2_ordinary_formations.?;
    const old = legacy.value.s2_ordinary_formations.?;
    const rel = c.ko_observers orelse return error.MissingTestKoObservers;
    // The previous actual package still loads; it cannot certify "no match".
    try std.testing.expect(old.ko_observers == null);
    const s = try Sources.read(a, actors);
    const powers = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, programs, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const party = [2]forms.PartyTarget{ try armedHuman(&s, powers, 1, 1), try armedHuman(&s, powers, 80, 2) };
    var before = try FightSample.init(old, 2, 1, 1, 0);
    var held: acts.Actions = .{};
    try prepareList(&held, &before, .{ 0, 0 }, party, s.all, fst, false);
    _ = try held.step(try held.ticket(), &before.cursor);
    for (0..2) |_| try std.testing.expectError(error.UnboundS2KoObservers, held.observeKnockout(held.records()[0].contact, &before.cursor));
    try std.testing.expect(held.phase == .require_knockout_observer and held.last_observation == null and held.party_turns[0].round_flags == 0x40 and before.cursor.cursor == 9);
    // Current compact actors are queried by original CID, never guessed from
    // formation position, campaign recruit flags or English display names.
    const nan = try s.human(18, 3, false);
    try std.testing.expect(nan.hp == 16);
    for (party) |victim| {
        const with_nanami = [_]forms.KoRelations.Member{
            .{ .cid = nan.cid, .status = nan.defender.actor.status }, .{ .cid = victim.cid, .status = 0x800000 },
        };
        try std.testing.expectEqualSlices(u8, &.{0}, (try rel.afterKnockout(1, &with_nanami)).items());
    }
    // Actual source victim 79 has TWO related observers. The relation-table
    // order is 49 then 74, even when their compact order is the opposite.
    // This is a conditional status observation, not either actor attacking.
    var ordered = [_]forms.KoRelations.Member{ .{ .cid = 74, .status = 0 }, .{ .cid = 79, .status = 0x800000 }, .{ .cid = 49, .status = 0 } };
    try std.testing.expectEqualSlices(u8, &.{ 2, 0 }, (try rel.afterKnockout(1, &ordered)).items());
    for ([_]u32{ 0x04000000, 0x00800000, 0x00200000 }) |blocked| {
        ordered[0].status = blocked;
        try std.testing.expectEqualSlices(u8, &.{2}, (try rel.afterKnockout(1, &ordered)).items());
    }
    ordered[1].status = 0;
    try std.testing.expectError(error.StaleS2Knockout, rel.afterKnockout(1, &ordered));

    for ([_]struct { r: u8, area: u8, formation: u32, first: u8, first_victim: u8, next: u8, hp: u16, damage: u16, count: usize, word: u32 }{
        .{ .r = 2, .area = 1, .formation = 0x37f44, .first = 2, .first_victim = 0, .next = 3, .hp = 20, .damage = 66, .count = 15, .word = 0x525f3673 },
        .{ .r = 8, .area = 2, .formation = 0x21c40, .first = 5, .first_victim = 1, .next = 2, .hp = 24, .damage = 295, .count = 21, .word = 0xd0102765 },
    }) |case| {
        var sample = try FightSample.init(c, case.r, case.area, 1, 0);
        var q: acts.Actions = .{};
        try prepareList(&q, &sample, .{ 0, 0 }, party, s.all, fst, false);
        _ = try q.step(try q.ticket(), &sample.cursor);
        const first = &q.records()[0].contact;
        try std.testing.expect(q.phase == .require_knockout_observer and first.issuer == case.first and first.affected == case.first_victim and
            q.enemies[first.issuer - q.n].ref.formation == case.formation);
        try std.testing.expectError(error.S2ActionListHeld, q.ticket());
        var copied = q;
        var forgery = first.*;
        forgery.amount += 1;
        try std.testing.expectError(error.StaleS2Knockout, copied.observeKnockout(first.*, &sample.cursor));
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(forgery, &sample.cursor));
        const prior = sample.cursor;
        var alternate = prior;
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(first.*, &alternate));
        _ = try sample.cursor.next();
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(first.*, &sample.cursor));
        sample.cursor = prior;
        const check = try q.observeKnockout(first.*, &sample.cursor);
        try std.testing.expectEqualDeep(prior, sample.cursor);
        try std.testing.expect(check.victim == case.first_victim and check.len == 0 and q.phase == .checked_knockout and
            q.party_turns[case.first_victim].round_flags == 0x40 and q.last_observation.?.cause == first and q.records().len == 1);
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(first.*, &sample.cursor));
        const second = (try q.step(try q.ticket(), &sample.cursor)).?;
        const last_victim = 1 - case.first_victim;
        try std.testing.expect(second.issuer == case.next and second.affected == last_victim and second.before.hp == case.hp and second.after.hp == 0 and
            second.kind == .hit and second.amount == case.damage and second.defeat == null and first.defeat == null and
            q.party_turns[case.first_victim].round_flags == 0 and q.party_turns[last_victim].round_flags == 0x40 and
            sample.cursor.cursor == case.count and sample.cursor.bios_state == case.word and q.count == 2);
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(first.*, &sample.cursor)); // earlier even though same attempt
        const last = &q.records()[1].contact;
        const end = sample.cursor;
        try std.testing.expect((try q.observeKnockout(last.*, &sample.cursor)).len == 0);
        if (case.r == 2) {
            // Both enemies spent their only turn. FCE8 does NOT call 400C8;
            // the final 0x40 remains set. An exhausted list isn't a result.
            try std.testing.expect((try q.step(try q.ticket(), &sample.cursor)) == null and q.phase == .list_exhausted);
            try std.testing.expectEqual(acts.Actions.Exit.no_party_control, try q.disposition()); // actual second human KO
            try std.testing.expect((try q.disposition()).queuedProgram() == null);
            try std.testing.expectEqualDeep(end, sample.cursor);
            try std.testing.expectEqual(@as(u16, 0x40), q.party_turns[last_victim].round_flags);
        } else {
            // Three pending ordinary enemy turns. Reject missing move state
            // before treating absence of a target as a consumed turn.
            const real_uses = q.uses;
            const real_turns = q.enemy_turns[0..q.m];
            var turn_before: [6]acts.order.Enemy = undefined;
            @memcpy(turn_before[0..q.m], real_turns);
            const prior_targets = q.targets;
            for (q.enemy_turns[0..q.m], q.uses[0..q.m]) |enemy_turn, *uses| {
                if (try enemy_turn.turn.pending()) uses.* = null;
            }
            for (0..2) |_| try std.testing.expectError(error.UnboundS2MoveUses, q.step(try q.ticket(), &sample.cursor));
            try std.testing.expectEqualDeep(end, sample.cursor);
            try std.testing.expectEqualDeep(turn_before[0..q.m], q.enemy_turns[0..q.m]);
            try std.testing.expect(q.phase == .checked_knockout);
            try std.testing.expectError(error.UnboundS2RoundDisposition, q.disposition());

            q.uses = real_uses;
            const last_ticket = try q.ticket();
            try std.testing.expect((try q.step(last_ticket, &sample.cursor)) == null and q.phase == .list_exhausted);
            try std.testing.expectError(error.S2ActionListHeld, q.ticket());
            try std.testing.expectEqual(acts.Actions.Exit.no_party_control, try q.disposition());
            // Reroll 3+2+1 speeds, 10 weighted attempts per issuer.
            // Neither the empty target pool nor direct slot-zero fallback draws.
            try std.testing.expectEqual(end.cursor + 36, sample.cursor.cursor);
            var word = end.bios_state.?;
            for (0..36) |_| _ = feedbackOracleDraw(&word);
            try std.testing.expectEqual(word, sample.cursor.bios_state.?);
            try std.testing.expectEqualDeep(real_uses, q.uses);
            try std.testing.expectEqualDeep(prior_targets, q.targets);
            for (q.enemy_turns[0..q.m]) |e| try std.testing.expect(!try e.turn.pending());
            try std.testing.expectEqual(@as(u16, 0), q.party_turns[last_victim].round_flags);
        }
        try std.testing.expect(q.count == 2 and q.people[0].hp == 0 and q.people[1].hp == 0);

        // Reuse the storage and random address for another visit with exactly
        // the same seed and original contact. A prior emitted value cannot
        // acknowledge the new cause even though its cell address now aliases.
        const old_first = first.*;
        sample = try FightSample.init(c, case.r, case.area, 1, 0);
        q = .{};
        try prepareListForVisit(&q, &sample, .{ 0, 0 }, party, s.all, fst, false, 20, null);
        const fresh = (try q.step(try q.ticket(), &sample.cursor)).?;
        try std.testing.expect(first == &q.records()[0].contact and fresh.origin.generation == 20 and old_first.origin.generation == 19 and fresh.amount == old_first.amount);
        try std.testing.expectError(error.StaleS2Knockout, q.observeKnockout(old_first, &sample.cursor));
        try std.testing.expect(q.phase == .require_knockout_observer and (try q.observeKnockout(fresh, &sample.cursor)).len == 0);
    }
    try std.testing.expect(party[0].hp == 24 and party[1].hp == 20);
}

test "KO command 9 queues one observed type-13 node; the shared actor host, not polling, finishes each holder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, "SUIKODEN_TEST_S2_KO_FORMATIONS");
    defer pkg.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var programs = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer programs.close(io);
    var loaded = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    const s = try Sources.read(a, actors);
    const powers = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, programs, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const catalog = loaded.value.s2_ordinary_formations.?;
    const nanami = try armedHuman(&s, powers, 18, 4);
    try std.testing.expect(nanami.hp == 16 and nanami.defender.offense.?.speed == 17 and nanami.defender.offense.?.attack == 21);
    try std.testing.expectEqual([3]u8{ 3, 14, 0 }, nanami.defender.actor.armor);
    // These are genuine neutral actor records in a controlled formation,
    // not an assertion about the late-game story roster or surviving icons.
    const Case = struct { r: u8, ar: u8, seed: u32, victim: u8, source: u32, killer: u8, damage: u16, draws: usize, word: u32 };
    for ([_]Case{
        .{ .r = 2, .ar = 1, .seed = 8, .victim = 1, .source = 0x37f44, .killer = 2, .damage = 54, .draws = 13, .word = 0x011f4695 },
        .{ .r = 8, .ar = 2, .seed = 0, .victim = 80, .source = 0x21c40, .killer = 5, .damage = 147, .draws = 11, .word = 0xafe533d7 },
    }) |tc| {
        const people = [_]forms.PartyTarget{ try armedHuman(&s, powers, tc.victim, 1), nanami };
        var f = try FightSample.init(catalog, tc.r, tc.ar, 1, tc.seed);
        try std.testing.expect(f.live[0].ref.formation == tc.source);
        var q: acts.Actions = .{};
        try prepareList(&q, &f, .{ null, null }, people, s.all, fst, false);
        if (tc.r == 2) {
            const miss = (try q.step(try q.ticket(), &f.cursor)).?;
            try std.testing.expect(miss.kind == .miss and miss.issuer == 3 and miss.target == 0 and miss.after.hp == 24 and f.cursor.cursor == 7);
        }
        const ko = (try q.step(try q.ticket(), &f.cursor)).?;
        try std.testing.expect(ko.affected == 0 and ko.issuer == tc.killer and ko.amount == tc.damage and ko.after.hp == 0 and ko.defeat == null);
        try std.testing.expectEqual(tc.draws, f.cursor.cursor);
        try std.testing.expectEqual(tc.word, f.cursor.bios_state.?);
        const held = try q.observeKnockout(ko, &f.cursor);
        try std.testing.expect(held.len == 1 and held.items()[0] == 1 and q.phase == .require_observer_effect);
        const before = q.count;
        var copy = f.cursor;
        try std.testing.expectError(error.StaleS2Knockout, q.applyObserverEffect(ko, &copy));
        var altered = ko;
        altered.amount += 1;
        try std.testing.expectError(error.StaleS2Knockout, q.applyObserverEffect(altered, &f.cursor));
        try std.testing.expect(q.count == before and q.meters[1] == 0);
        const event = try q.applyObserverEffect(ko, &f.cursor);
        try std.testing.expect(q.ownsObserver(event) and q.records().len == before + 1 and q.records()[before] == .observers and
            event.issuer == 0 and event.len == 1 and std.meta.eql(event.cause, ko.origin));
        try std.testing.expectEqualDeep(acts.ObserverRecord.Effect{ .compact = 1, .cid = 18, .before = 0x08000000, .after = 0x08020000 }, event.items()[0]);
        try std.testing.expect(q.people[1].defender.actor.status == 0x08020000 and q.party_turns[1].status == 0x08020000 and
            q.people[1].hp == 16 and q.people[0].hp == 0 and q.meters[1] == 100 and q.party_turns[0].turn.used == 0 and q.party_turns[1].turn.used == 0);
        try std.testing.expectError(error.StaleS2Knockout, q.applyObserverEffect(ko, &f.cursor));
        if (tc.r == 8) {
            // This older caller has not supplied the native side-duration byte.
            try std.testing.expectError(error.UnboundS2PostObserverStats, q.step(try q.ticket(), &f.cursor));
            try std.testing.expect(q.phase == .observer_recorded and f.cursor.cursor == tc.draws and f.cursor.bios_state == tc.word);
            continue;
        }
        try std.testing.expect((try q.step(try q.ticket(), &f.cursor)) == null and q.phase == .list_exhausted);
        const playback = s2_research.ko_playback;
        const host = battle.actor_host;
        var act: [4]host.Actor = @splat(host.Actor.anchor(.{ 0, 0, 0 }, .{ 0, 0, 0 }, null));
        var rt: host.Runtime = .{ .actors = &act };
        var row: [4]playback.Row = undefined;
        for (&row, 0..) |*r, i| r.* = .{ .identity = if (i < 2) .{ .party = people[i].cid } else .{ .enemy = q.enemies[i - 2].ref }, .flags = 1, .status = if (i == 0) ko.after.status else 0, .amount = 37, .scratch = @splat(73) };
        // Controlled playback cutpoint *after* prior hit presentation. We
        // do not use a KO status or result flag to advance any original head.
        var view = playback.View{ .list = &q, .runtime = &rt, .rows = &row, .particles = null, .selected = ko.origin };
        var player: playback.Playback = .{};
        try std.testing.expectError(error.StaleS2ObserverPlayback, player.begin(&view, event));
        view.selected = event.origin;
        var fake = event;
        fake.effects[0].after ^= 4;
        try std.testing.expectError(error.StaleS2ObserverPlayback, player.begin(&view, fake));
        act[2].highlights = 1;
        try std.testing.expect(!try player.begin(&view, event)); // a different, ACTIVE compact is busy
        row[2].flags &= ~@as(u16, 1); // inactive busy actor is no native wait
        try std.testing.expectError(error.UnboundS2ObserverIcon, player.begin(&view, event));
        var pool: [24]playback.Particle = @splat(.{ .flags = 2, .handle = 0 });
        pool[9] = .{ .flags = 0, .handle = 0 };
        view.particles = &pool;
        try std.testing.expectError(error.UnboundS2ObserverIcon, player.begin(&view, event));
        try std.testing.expect(!view.may_advance_record and q.observed_nodes == 0 and row[1].status == 0 and act[1].machine == null);
        // Deliberately occupied control (not a claim about the actual scene):
        // with no free effect row the original skips ONLY the new status icon.
        pool[9].handle = 17;
        row[1].status = 4; // unbound independent displayed prior
        try std.testing.expectError(error.UnboundS2ObserverDisplayTransition, player.begin(&view, event));
        row[1].status = 0; // actual held visual input, not copied from numerical +88
        act[1].signals = 0xf425;
        act[1].position_q12 = .{ 49152, -4096, 10240 };
        try std.testing.expect(try player.begin(&view, event));
        try std.testing.expect(view.may_advance_record and row[1].status == 0x08020000 and row[1].amount == 37 and act[1].owner == 1 and
            row[1].flags == 3 and row[1].program_id == 99 and std.meta.eql(row[1].target_q12, act[1].position_q12) and
            act[1].signals == 0x425 and act[1].highlights == 1 and act[1].machine.?.remaining == 1 and !player.complete());
        var competing: playback.Playback = .{};
        try std.testing.expectError(error.StaleS2ObserverPlayback, competing.begin(&view, event));
        var alias = player;
        try std.testing.expectError(error.StaleS2ObserverPlayback, alias.observeHalt(&view, 1));
        try std.testing.expectError(error.StaleS2ObserverPlayback, player.observeHalt(&view, 0));
        for (0..2) |_| try std.testing.expect(!try player.observeHalt(&view, 1));
        try rt.stepActor(2); // different actor cannot resume the program
        try std.testing.expect(!try player.observeHalt(&view, 1));
        view.selected = ko.origin; // another selected node cannot steal this actor's installed job
        act[1].highlights |= 8; // op38 clears BOTH original self bits
        try rt.stepActor(1);
        try std.testing.expect(act[1].machine.?.halted and act[1].highlights == 0 and act[1].control_scratch == null and
            std.mem.allEqual(u16, &row[1].scratch, 0));
        try std.testing.expect(try player.observeHalt(&view, 1) and player.complete());
        try std.testing.expectError(error.StaleS2ObserverPlayback, player.observeHalt(&view, 1));
        try std.testing.expect(row[1].amount == 37 and row[0].amount == 37 and row[0].scratch[0] == 73 and
            q.records().len == before + 1 and q.people[1].hp == 16 and q.people[0].hp == 0 and q.phase == .list_exhausted and
            f.cursor.cursor == tc.draws and f.cursor.bios_state == tc.word);
        // This resource-free dispatch cannot execute a sprite, motion, or any external action.
        const bad = battle.actor_program.Program{ .id = "bad", .instructions = &.{ .{ .command = .{ .animation = 1 } }, .{ .halt = {} } } };
        try std.testing.expectError(error.InvalidControlProgram, rt.dispatchSelfControl(2, bad, &row[2].scratch));
        try std.testing.expect(act[2].machine == null);
    }
    // +11 and +12 clear even if the respective status was already absent.
    var timers = acts.Timers{ .status12 = 7, .status13 = 4 };
    var meter: u8 = 36;
    try std.testing.expectEqual(@as(u32, 0x08020020), acts.setFury(0x08080020, &meter, &timers));
    try std.testing.expect(meter == 100 and timers.status12 == 0 and timers.status13 == 0);
}

test "post-Fury selection refreshes current armed rows and realigns before the next guarded contact on VC02 and VI03" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, "SUIKODEN_TEST_S2_KO_FORMATIONS");
    defer pkg.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var programs = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer programs.close(io);
    var loaded = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    const s = try Sources.read(a, actors);
    const powers = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, programs, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const catalog = loaded.value.s2_ordinary_formations.?;
    const Case = struct { region: u8, area: u8, formation: u32, cid: u8, seed: u32, first: u8, cost1: u16, count1: usize, word1: u32, next: u8, cost2: u16, count2: usize, word2: u32, hp: u16 };
    for ([_]Case{
        .{ .region = 2, .area = 1, .formation = 0x37f44, .cid = 1, .seed = 4, .first = 3, .cost1 = 32, .count1 = 8, .word1 = 0x0c954b9c, .next = 2, .cost2 = 28, .count2 = 14, .word2 = 0x4a17ab46, .hp = 16 },
        .{ .region = 8, .area = 2, .formation = 0x21c40, .cid = 80, .seed = 0, .first = 5, .cost1 = 147, .count1 = 11, .word1 = 0xafe533d7, .next = 3, .cost2 = 147, .count2 = 20, .word2 = 0x44fde85c, .hp = 16 },
        // Same real VC02 rows and original loadout, with a deliberately
        // modified current HP capacity to exercise a surviving furious target.
        .{ .region = 2, .area = 1, .formation = 0x37f44, .cid = 1, .seed = 4, .first = 3, .cost1 = 32, .count1 = 8, .word1 = 0x0c954b9c, .next = 2, .cost2 = 28, .count2 = 14, .word2 = 0x4a17ab46, .hp = 48 },
    }) |c| {
        var f = try FightSample.init(catalog, c.region, c.area, 1, c.seed);
        try std.testing.expect(f.live[0].ref.formation == c.formation);
        var party = [_]forms.PartyTarget{ try armedHuman(&s, powers, c.cid, 1), try armedHuman(&s, powers, 18, 4) };
        try std.testing.expect(party[1].hp == 16 and party[1].defender.offense.?.attack == 21);
        party[1].hp = c.hp;
        party[1].max_hp = c.hp;
        var q: acts.Actions = .{};
        // C7544 clears the signed +2587 duration at battle construction;
        // these two confirmed Defends and ordinary moves never arm it.
        try prepareListForVisit(&q, &f, .{ null, null }, party, s.all, fst, false, 27, 0);
        const first = (try q.step(try q.ticket(), &f.cursor)).?;
        try std.testing.expect(first.issuer == c.first and first.affected == 0 and first.amount == c.cost1 and first.after.hp == 0 and
            f.cursor.cursor == c.count1 and f.cursor.bios_state == c.word1 and first.defeat == null);
        try std.testing.expect((try q.observeKnockout(first, &f.cursor)).len == 1);
        const event = try q.applyObserverEffect(first, &f.cursor);
        try std.testing.expect(event.items()[0].cid == 18 and q.people[1].defender.actor.formation_slot == 1 and q.people[0].defender.actor.formation_slot == 4);
        const t = try q.ticket();
        const prior = f.cursor;
        const basis = q.people[1].defender.basis.?;
        q.people[1].defender.basis = null;
        try std.testing.expectError(error.UnboundS2PostObserverStats, q.step(t, &f.cursor));
        q.people[1].defender.basis = basis;
        q.people[1].defender.basis.?.cid = c.cid;
        try std.testing.expectError(error.StaleS2CommandActor, q.step(t, &f.cursor));
        q.people[1].defender.basis = basis;
        q.people[1].defender.actor.status |= 0x40; // weapon-level debuff isn't neutral
        try std.testing.expectError(error.UnboundS2RoundModifiers, q.step(t, &f.cursor));
        q.people[1].defender.actor.status &= ~@as(u32, 0x40);
        try std.testing.expect(q.people[1].hp == c.hp and q.people[1].defender.offense.?.attack == 21 and q.count == 2 and q.ownsObserver(event));
        try std.testing.expectEqualDeep(prior, f.cursor);
        const next = (try q.step(t, &f.cursor)).?;
        const end = f.cursor;
        const d = q.people[1].defender;
        try std.testing.expect(q.ownsObserver(event) and q.records()[0].contact.amount == c.cost1 and next.issuer == c.next and next.target == 1 and next.affected == 1 and next.defeat == null);
        try std.testing.expect(next.kind == .hit and next.amount == c.cost2 and next.before.hp == c.hp and next.before.status == 0x08020000 and next.after.hp == c.hp -| c.cost2 and
            next.draws.from == c.count1 and next.draws.to == c.count2 and f.cursor.bios_state == c.word2 and q.meters[1] == 100);
        try std.testing.expect(d.basis.?.words[0] == 21 and d.offense.?.attack == 31 and d.defense == 20 and d.evasion == 13 and d.offense.?.speed == 17 and d.offense.?.luck == 13);
        if (next.after.hp == 0) {
            try std.testing.expect(next.after.status == 0x00800000 and (try q.observeKnockout(next, &f.cursor)).len == 0);
            try std.testing.expect((try q.step(try q.ticket(), &f.cursor)) == null);
            if (c.region == 8) {
                try std.testing.expectEqual(end.cursor + 36, f.cursor.cursor);
                var word = end.bios_state.?;
                for (0..36) |_| _ = feedbackOracleDraw(&word);
                try std.testing.expectEqual(word, f.cursor.bios_state.?);
            } else try std.testing.expectEqualDeep(end, f.cursor);
        } else {
            try std.testing.expect(next.after.status == 0x08020000 and q.people[1].hp == 20);
            try std.testing.expect((try q.step(try q.ticket(), &f.cursor)) == null);
            try std.testing.expectEqualDeep(end, f.cursor);
        }
        try std.testing.expect(q.count == 3 and q.ownsObserver(event));
    }
}

test "issued hits and misses borrow the actual issuer and active recipient programs without advancing playback" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, "SUIKODEN_TEST_S2_PROGRAM_FORMATIONS");
    defer pkg.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var overlays = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer overlays.close(io);
    var parsed = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer parsed.deinit();
    const c = parsed.value.s2_ordinary_formations.?;
    const s = try Sources.read(a, actors);
    const powers = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, overlays, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const Case = struct { region: u8, area: u8, seed: u32, physical: u8, cid: u8, issuer: u8, hp: u16, amount: u16, draws: usize, state: u32, formation: u32, enemy: u32, p1: u32, recipient: u32, sector: u32, hit_row: u32, pose: u8, piece: u8 };
    for ([_]Case{
        .{ .region = 2, .area = 1, .seed = 8, .physical = 2, .cid = 1, .issuer = 3, .hp = 24, .amount = 0, .draws = 7, .state = 0x1857fb23, .formation = 0x37f44, .enemy = 0x4690c, .p1 = 0x46a0c, .recipient = 0x11c, .sector = 91212, .hit_row = 0x31c0, .pose = 11, .piece = 22 },
        .{ .region = 8, .area = 2, .seed = 0, .physical = 3, .cid = 80, .issuer = 5, .hp = 0, .amount = 147, .draws = 11, .state = 0xafe533d7, .formation = 0x21c40, .enemy = 0x2aa24, .p1 = 0x2ab14, .recipient = 0x2acb0, .sector = 90792, .hit_row = 0x341c, .pose = 1, .piece = 4 },
    }) |cc| {
        var f = try FightSample.init(c, cc.region, cc.area, 1, cc.seed);
        const party = [_]forms.PartyTarget{ try armedHuman(&s, powers, cc.cid, 1), try armedHuman(&s, powers, 18, 4) };
        var q: acts.Actions = .{};
        try prepareListForVisit(&q, &f, .{ null, null }, party, s.all, fst, false, 109, 0);
        const t = try q.ticket();
        // No material binding to an unissued turn, even with the right pick.
        try std.testing.expectError(error.StaleS2ActionFrame, q.incomingPrograms(t));
        const r = (try q.step(t, &f.cursor)).?;
        const resource = try q.incomingPrograms(t);
        try std.testing.expect(resource.record == &q.records()[0].contact and r.issuer == cc.issuer and r.target == 0 and r.affected == 0 and r.amount == cc.amount and q.people[0].hp == cc.hp and f.cursor.cursor == cc.draws and f.cursor.bios_state == cc.state);
        try std.testing.expect(resource.enemy.physical == cc.physical and resource.enemy.formation == cc.formation and resource.enemy.profile == cc.enemy and resource.attack.id == 1 and resource.attack.source == cc.p1 and resource.active.cid == cc.cid and resource.active.lba == cc.sector and resource.active.hit_row == cc.hit_row);
        if (cc.amount == 0) {
            try std.testing.expect(r.kind == .miss and resource.reaction == .miss and resource.waitMask() == 1 and resource.reaction.miss.source == cc.recipient and resource.reaction.miss.steps[0].cue.sequence == 11 and resource.reaction.miss.steps[1].cue.motion.mode == 5);
            // P3 waits on the ISSUER at both later points, not on a queued
            // numerical result or the recipient's one-frame initial clip.
            var seen: u8 = 0;
            for (resource.reaction.miss.steps) |step| if (step.cue == .wait_signal) {
                const m = step.cue.wait_signal;
                seen += 1;
                try std.testing.expect(m.other and m.set and m.bits == @as(u16, 1) << @intCast(seen));
            };
            try std.testing.expect(seen == 2);
        } else {
            try std.testing.expect(r.kind == .hit and resource.reaction == .hit and resource.waitMask() == 2 and resource.reaction.hit.program == cc.recipient and r.after.status & 0x800000 != 0);
            // VI03 P8 reaches the real number/effect owner after selecting
            // the victim-owned pose. Finding it doesn't allocate particles.
            try std.testing.expect(resource.reaction.hit.steps[4].op == .queue_number and resource.reaction.hit.steps[5].op == .child);
        }
        const pose = try resource.firstRecipientPose();
        var cursor = try forms.feedback.Cursor.start(pose);
        try std.testing.expect(pose.id == cc.pose and !pose.loops and pose.frames.len == 1 and cursor.frame().piece == cc.piece and cursor.remaining == 1 and cursor.playing);
        cursor.tick();
        try std.testing.expect(!cursor.playing); // pose in isolation, not BC440/BE434 acknowledgement
        const again = try q.incomingPrograms(t);
        try std.testing.expect(again.record == resource.record and again.attack == resource.attack);
        var copy = q;
        try std.testing.expectError(error.StaleS2ActionFrame, copy.incomingPrograms(t));
        var other = t;
        other.generation += 1;
        try std.testing.expectError(error.StaleS2ActionFrame, q.incomingPrograms(other));
        const prior = q.b.active_programs;
        q.b.active_programs = &.{};
        try std.testing.expectError(error.UnboundS2ActiveActor, q.incomingPrograms(t));
        q.b.active_programs = prior;
        try std.testing.expect(q.count == 1 and q.observed_nodes == 0 and q.people[0].hp == cc.hp and f.cursor.cursor == cc.draws and f.cursor.bios_state == cc.state);
    }
    // Different failure classes: a real numerical profile with unsupported
    // first attack opcode vs a weighted sibling never admitted numerically.
    const vg = c.findDiagnostic(6, 1, 1).?;
    const v = try vg.encounter.at(6);
    for (v.slots) |slot| if (slot) |m| {
        const bank = vg.area.enemies[m.profile].programs.?;
        for (bank.acts) |t| try std.testing.expect(t.id != 1);
        try std.testing.expect(bank.recipient_program != null and bank.knockout == null);
        switch (m.local_id) {
            6 => try std.testing.expect(bank.record == 0x41e14 and bank.acts.len == 1 and bank.acts[0].id == 3),
            5 => try std.testing.expect(bank.record == 0x3fb0c and bank.acts.len == 0),
            else => return error.WrongTestFormation,
        }
    };
    try std.testing.expect(c.findDiagnostic(9, 17, 1) == null);
    // A forged physical source link must not pass the ordinary strict reader.
    var bank = vg.area.enemies[v.slots[0].?.profile].programs.?;
    bank.binding.?.area += 1;
    try std.testing.expectError(error.StaleS2ActorPrograms, bank.checkOwner(vg.area.region, vg.area.area, bank.record, bank.binding.?.sprite));
}

test "native ordinary issuer drives its own pose, motion and fixed children before the actual hit or evade pose" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, "SUIKODEN_TEST_S2_PROGRAM_FORMATIONS");
    defer pkg.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var overlays = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer overlays.close(io);
    var loaded = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    const s = try Sources.read(a, actors);
    const pow = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, overlays, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const ph = s2_research.contact;
    const ko = s2_research.ko_playback;
    const ah = battle.actor_host;
    for ([_]enum { vc, vi, vb, vc_full, vb_full, vb_one, vb_no_depth, vb_tail, vb_digit_wait }{ .vc, .vi, .vb, .vc_full, .vb_full, .vb_one, .vb_no_depth, .vb_tail, .vb_digit_wait }) |site| {
        const vb = site == .vb or site == .vb_full or site == .vb_one or site == .vb_no_depth or site == .vb_tail or site == .vb_digit_wait;
        const hit = site == .vi or vb;
        const stress = site == .vi;
        const full = site == .vc_full or site == .vb_full;
        const cid: u8 = if (hit) 80 else 1;
        var f = try FightSample.init(loaded.value.s2_ordinary_formations.?, if (stress) 8 else if (hit) 1 else 2, if (stress) 2 else if (hit) 16 else 1, 1, if (stress) 0 else if (hit) 51 else 8);
        var people = [_]forms.PartyTarget{ try armedHuman(&s, pow, cid, 1), try armedHuman(&s, pow, 18, 4) };
        // Controlled current HP capacity, not the late-story roster or an
        // altered target. The previous low-HP VI03 route correctly cannot
        // finish the list after both are KO'd. The identical first foe/KO on
        // Jowy may be played only once all other numbers are truly issued.
        if (stress) {
            people[1].hp = 999;
            people[1].max_hp = 999;
        }
        var q: acts.Actions = .{};
        try prepareListForVisit(&q, &f, .{ null, null }, people, s.all, fst, false, 203, 0);
        const t = try q.ticket();
        const first = (try q.step(t, &f.cursor)).?;
        try std.testing.expect(first.amount == (if (stress) @as(u16, 147) else if (hit) @as(u16, 13) else 0) and first.target == 0 and (if (stress) first.issuer == 5 else if (hit) first.issuer >= 2 else first.issuer == 3));
        const n: @TypeOf(t.index) = q.n + q.m;
        var body: [12]ah.Actor = @splat(ah.Actor.anchor(.{ 0, 0, 0 }, .{ 0, 0, 0 }, null));
        var rows: [12]ko.Row = undefined;
        const ground = q.b.area.ground(q.b.encounter.*) orelse return error.ExpectedRealOriginalGround;
        {
            const Sha = std.crypto.hash.sha2.Sha256;
            var hasher = Sha.init(.{});
            var encoded: [6]u8 = undefined;
            for (ground.vertices) |vtx| {
                for (vtx, 0..) |xyz, ax| std.mem.writeInt(i16, encoded[ax * 2 ..][0..2], xyz, .little);
                hasher.update(&encoded);
            }
            var digest: [32]u8 = undefined;
            hasher.final(&digest);
            var expected: [32]u8 = undefined;
            const text: []const u8 = if (stress) "3b92cfdf6bc6b20e0a5cae5051a2ce1cc2633c9dcdca3636984b3e5ce4fb77dc" else if (hit) "f073752ab99aa98cda0d3c5e923f5778a9177543510c7df90e5906d97d6387dc" else "29519042697bf0d05b39795533c1897d73800878a86b217900d89d83d9d60883";
            _ = try std.fmt.hexToBytes(&expected, text);
            try std.testing.expectEqualSlices(u8, &expected, &digest);
            if (vb) try std.testing.expectEqual(@as(i32, -73), try ground.at(-510, -190));
        }
        const v = try q.b.encounter.at(f.live[0].ref.ordinal);
        for (rows[0..n], body[0..n], 0..) |*r, *b, i| {
            r.* = .{ .identity = if (i < 2) .{ .party = people[i].cid } else .{ .enemy = q.enemies[i - 2].ref }, .flags = 1, .status = 0, .amount = 0, .scratch = @splat(0) };
            // 800EE490[slot] +170, normal two-character compact. Enemy
            // slots retain the physical transform from the original layout.
            var pos: [3]i32 = if (i == 0) .{ 130, -50, 0 } else if (i == 1) .{ 210, -50, 0 } else v.slots[q.enemies[i - 2].ref.physical].?.position;
            pos[2] += try ground.at(pos[0], pos[1]);
            for (&pos) |*coord| coord.* <<= 12;
            b.* = ah.Actor.anchor(pos, pos, null);
        }
        var runtime: ah.Runtime = .{ .actors = body[0..n] };
        var cells: [24]ko.Particle = @splat(.{ .flags = 0, .handle = 0 });
        cells[0] = .{ .flags = 2, .handle = 0 };
        cells[1] = .{ .flags = 0, .handle = 88 };
        if (full) for (cells[2..]) |*cell| {
            cell.* = .{ .flags = 2, .handle = 0 };
        };
        if (site == .vb_one) for (cells[5..]) |*cell| {
            cell.* = .{ .flags = 0, .handle = 89 };
        };
        var pool = ph.FixedPool{ .cells = &cells };
        var view = ko.View{ .list = &q, .selected = t, .runtime = &runtime, .rows = rows[0..n], .particles = &cells };
        // Controlled current controller, initialized from this formation's
        // actual authored camera block, not a claim about the prior camera path.
        var camera: ph.attachment.camera.ActorController = undefined;
        if (vb) {
            camera = try originalChildCamera(a, overlays);
            view.child_camera = &camera;
            view.party_updates = true;
            if (site != .vb_no_depth) rows[0].flags |= 2; // original prior row admitted for CFDA0, separate from P8 install
            rows[0].depth_inputs = .{ .bias = 0, .fixed = 0 }; // CFC14/CFC18 constructor priors
        }
        var driver: ph.Contact = .{};
        try std.testing.expectError(error.S2ActionListHeld, driver.begin(&view, &pool));
        var prev = first;
        while (true) {
            if (q.phase == .require_knockout_observer) {
                const obs = try q.observeKnockout(prev, &f.cursor);
                if (obs.len > 0) _ = try q.applyObserverEffect(prev, &f.cursor);
            }
            const next = try q.step(try q.ticket(), &f.cursor);
            prev = next orelse break;
        }
        try std.testing.expect(q.phase == .list_exhausted);
        const cursor = f.cursor;
        const finalhp = [2]u16{ q.people[0].hp, q.people[1].hp };
        const node_count = q.count;
        const issuer = &body[first.issuer];
        const recipient = &body[0];
        issuer.highlights = 4;
        try std.testing.expect(!try driver.begin(&view, &pool));
        issuer.highlights = 0;
        const actual_area = q.b.area;
        var missing = actual_area.*;
        missing.grounds = &.{};
        q.b.area = &missing;
        try std.testing.expectError(error.UnboundS2Ground, driver.begin(&view, &pool));
        q.b.area = actual_area;
        try std.testing.expect(try driver.begin(&view, &pool));
        var duplicate: ph.Contact = .{};
        try std.testing.expectError(error.StaleS2ContactHost, duplicate.begin(&view, &pool));
        var copied = driver;
        try std.testing.expectError(error.StaleS2ContactHost, copied.callbackPass());
        try std.testing.expect(issuer.highlights == 1 and recipient.highlights == 8 and issuer.animation == 4 and !issuer.machine.?.halted and issuer.machine.?.pc == (if (vb) @as(usize, 4) else 3));
        try std.testing.expectError(error.S2ActorCallbackOrder, driver.actorPass());
        issuer.signals |= driver.resource.waitMask();
        try std.testing.expectError(error.UnownedS2ContactSignal, driver.callbackPass());
        issuer.signals &= ~driver.resource.waitMask();
        const opening_x = issuer.position_q12;
        var published: [2]bool = @splat(false);
        var first_motion: ?usize = null;
        var first_cell: ?usize = null;
        var first_signal: ?usize = null;
        while (driver.callback < 240) {
            if (issuer.animation == 4) {
                const clip = driver.clip.?;
                published[@intFromBool(clip.index != 0)] = true;
                try std.testing.expect(clip.frame().piece == if (hit) @as(u8, 3) + clip.index else @as(u8, 4) + clip.index);
            }
            if (issuer.movement != null and first_motion == null) {
                first_motion = driver.callback;
                try std.testing.expect(issuer.movement.?.remaining == 19 and !std.meta.eql(opening_x, issuer.position_q12) and issuer.signals & 0x200 != 0);
            }
            if (driver.fixed_count > 0 and first_cell == null) {
                first_cell = driver.callback;
                try std.testing.expect(driver.fixed_count == 2 and driver.fixed[0].script == 0 and driver.fixed[1].script == 1 and driver.fixed[0].delay == 1 and driver.fixed[1].delay == 5 and issuer.movement == null);
                if (full) try std.testing.expect(driver.fixed[0].slot == null and driver.fixed[1].slot == null and cells[2].handle == 0) else try std.testing.expect(driver.fixed[0].slot == 2 and driver.fixed[1].slot == 3 and cells[2].handle != 0 and cells[3].handle != 0);
                try std.testing.expectEqual([3]i16{ 95, -60, 0 }, driver.fixed[0].position);
            }
            if (issuer.signals & 1 != 0 and first_signal == null) first_signal = driver.callback;
            if (try driver.callbackPass()) |receipt| {
                try std.testing.expect(receipt.ticket.owner == &q and receipt.ticket.index == t.index and receipt.source == if (stress) @as(u32, 0x2acb0) else if (hit) driver.resource.reaction.hit.program else 0x11c);
                try std.testing.expect(receipt.piece == (if (hit) @as(u8, 4) else 22) and recipient.animation == receipt.sequence and recipient.frame == 0 and recipient.frame_remaining == 1);
                try std.testing.expect(if (hit) receipt.next == (if (stress) ph.Boundary.recipient_number else .recipient_child) and receipt.visual_amount == first.amount and receipt.visual_status == first.after.status else receipt.next == .recipient_motion and receipt.visual_amount == 0 and receipt.visual_status == 0);
                try std.testing.expectError(error.S2ActorCallbackOrder, driver.callbackPass());
                try std.testing.expectError(error.S2ActorCallbackOrder, driver.graphicsTail());
                if (try driver.pendingRecipientChild()) |cmd| {
                    try std.testing.expect(vb and cmd.pool == &pool and cmd.source_pc == receipt.source + 24 and std.meta.eql(cmd.ticket, t) and cmd.sprite_extent_lba == 90792 and cmd.sequence == 1 and cmd.piece == 4);
                    try std.testing.expect(cmd.child.group == 1 and cmd.child.selector_word == 6159 and cmd.child.resource == 36 and cmd.child.delay == 0 and (pool.managed[2] != null) == !full and (pool.managed[3] != null) == !full and pool.managed[4] == null);
                    try std.testing.expect(std.meta.eql(cmd, (try driver.pendingRecipientChild()).?));
                } else try std.testing.expect(!vb);
                // Independent raw P1/own-sequence envelopes, measured after the actual actor machine and before its next graphics tail.
                try std.testing.expect(first_motion != null and first_cell != null and first_signal != null and published[0] and published[1]);
                if (stress) {
                    try std.testing.expect(first_motion.? == 11 and first_cell.? == 31 and first_signal.? == 33 and receipt.callback == 59 and finalhp[0] == 0 and finalhp[1] == 409);
                } else if (!hit) {
                    try std.testing.expect(first_motion.? == 12 and first_cell.? == 32 and first_signal.? == 56 and receipt.callback == 56 and finalhp[0] == 0 and finalhp[1] == 16);
                } else {
                    try std.testing.expect(q.count == 3 and finalhp[0] == 7 and finalhp[1] == 16 and driver.fixed_count == 2 and first_motion.? == 12 and first_cell.? == 35 and first_signal.? == 29 and receipt.callback == 35 and driver.resource.attack.source == 0x34f34 and receipt.source == 0x350c4);
                }
                std.debug.print("S2 Contact {s}: issued {d} records / ending HP {d},{d}, draws {d}:{x}; P1 {x} first motion {d} fixed {any} first sig1 {d}, recipient callback {d} {x} seq{d}/piece{d} flags={x} amount={d} cues {any}\n", .{ @tagName(site), q.count, finalhp[0], finalhp[1], cursor.cursor, cursor.bios_state.?, driver.resource.attack.source, first_motion.?, first_cell, first_signal.?, receipt.callback, receipt.source, receipt.sequence, receipt.piece, receipt.visual_status, receipt.visual_amount, driver.cues[0..driver.cue_count] });
                break;
            }
            try driver.graphicsTail();
            if (issuer.animation == 4) published[@intFromBool(driver.clip.?.index != 0)] = true;
            try std.testing.expectError(error.S2ActorCallbackOrder, driver.graphicsTail());
            try driver.actorPass();
        }
        try std.testing.expect(driver.receipt != null and q.count == node_count and q.contact_nodes == 1 and people[0].hp == if (hit) @as(u16, 20) else 24);
        try std.testing.expectEqualDeep(cursor, f.cursor);
        try std.testing.expectEqual(finalhp, [2]u16{ q.people[0].hp, q.people[1].hp });
        try std.testing.expect(cells[0].flags == 2 and cells[1].handle == 88 and !view.may_advance_record);
        if (!hit) {
            try verifyMissReturn(&driver, &view, &q, full);
            try std.testing.expectEqualDeep(cursor, f.cursor);
            try std.testing.expectEqual(finalhp, [2]u16{ q.people[0].hp, q.people[1].hp });
            try std.testing.expect(q.count == node_count and q.phase == .list_exhausted and q.contact_nodes == 1 and q.released_contacts == 1 and q.observed_nodes == 0);
        } else {
            try std.testing.expectError(error.S2ContactNotContinuable, driver.resumeMiss());
            try std.testing.expect(try driver.takeMissRelease() == null and q.released_contacts == 0);
            if (site == .vb_no_depth) {
                view.registered_children = &q.b.child_bank.?;
                try std.testing.expect(view.rows[0].flags & 2 != 0 and driver.depth == null);
                try std.testing.expectError(error.UnboundS2ChildTransform, driver.resumeChildren(&f.cursor));
                try std.testing.expectEqualDeep(cursor, f.cursor);
            } else if (site == .vb_tail or site == .vb_digit_wait) try verifyHitTail(&driver, &view, &f.cursor, site == .vb_digit_wait) else if (vb) try verifyChildBurst(&driver, &view, &f.cursor, if (full) 0 else if (site == .vb_one) 1 else 3) else try std.testing.expectError(error.S2ContactNotContinuable, driver.resumeChildren(&f.cursor));
            try std.testing.expectEqual(finalhp, [2]u16{ q.people[0].hp, q.people[1].hp });
            try std.testing.expect(q.released_contacts == @intFromBool(site == .vb_tail or site == .vb_digit_wait) and q.count == node_count and q.phase == .list_exhausted);
        }
    }
}

fn originalChildCamera(a: A, files: std.Io.Dir) !s2_research.contact.attachment.camera.ActorController {
    const d = try files.readFileAlloc(io, "areas/VB17.BIN", a, .limited(1024 * 1024));
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(d, &h, .{});
    try std.testing.expectEqualStrings("806a0dafbb8c13bbdac71344e4c1b54d9f10b93ccee918e50760764ffbf2e511", &std.fmt.bytesToHex(h, .lower));
    // VB17's original shatter initializer calls D4038 with this specific
    // immediate address; test injection fixes the view, NOT battle time.
    const pc = 0x4dd0;
    try std.testing.expectEqual(@as(u32, 0x34424038), std.mem.readInt(u32, d[pc + 4 ..][0..4], .little));
    const addr = (std.mem.readInt(u32, d[pc + 8 ..][0..4], .little) & 65535) * 65536 +% @as(u32, @bitCast(@as(i32, std.mem.readInt(i16, d[pc + 12 ..][0..2], .little))));
    try std.testing.expectEqual(@as(u32, 0x801375a0), addr);
    var ch: [9]i32 = undefined;
    for (&ch, 0..) |*c, i| c.* = std.mem.readInt(i16, d[addr - 0x8010dc50 + 2 * i ..][0..2], .little);
    return .init(.{ .angles = ch[0..3].*, .scale = ch[3..6].*, .focus = ch[6..9].*, .translation = .{ 0, 0, 1024 } });
}
test "S2 native contact projection uses both entire original trigonometric tables rather than the S1 table" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var files = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer files.close(io);
    const raw = try files.readFileAlloc(io, "max_slus.bin", a, .limited(2 * 1024 * 1024));
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &hash, .{});
    try std.testing.expectEqualStrings("7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1", &std.fmt.bytesToHex(hash, .lower));
    const base = std.mem.readInt(u32, raw[24..28], .little);
    for (0..4096) |i| {
        const sp = s2_research.contact.attachment.sincos(@intCast(i));
        for (sp, 0..) |v, k| try std.testing.expectEqual(v, @as(i32, std.mem.readInt(i16, raw[2048 + 0x80103110 - base + 4 * i + 2 * k ..][0..2], .little)));
        if (i <= 1024) try std.testing.expectEqual(sp[0], @as(i32, std.mem.readInt(i16, raw[2048 + 0x801022c0 - base + 2 * i ..][0..2], .little)));
    }
}

fn verifyChildBurst(p: *s2_research.contact.Contact, v: *s2_research.ko_playback.View, rng: anytype, accepted: u8) !void {
    const q = v.list;
    const prior = rng.*;
    const cells = p.cells.*;
    const r = p.resource.record;
    const before = p.receipt.?;
    const req = (try p.pendingRecipientChild()).?;
    try std.testing.expectError(error.UnboundS2ChildBank, p.resumeChildren(rng));
    var foreign = q.b.child_bank.?;
    v.registered_children = &foreign;
    try std.testing.expectError(error.UnboundS2ChildBank, p.resumeChildren(rng));
    v.registered_children = &q.b.child_bank.?; // controlled already registered FST table[12]
    const sh = v.rows[r.target].scratch;
    v.rows[r.target].scratch[0] = 98;
    try std.testing.expectError(error.UnboundS2ChildStyle, p.resumeChildren(rng));
    v.rows[r.target].scratch = sh;
    const camera = v.child_camera;
    v.child_camera = null;
    try std.testing.expectError(error.UnboundS2ChildTransform, p.resumeChildren(rng));
    v.child_camera = camera;
    var wrong = camera.?.*;
    v.child_camera = &wrong;
    try std.testing.expectError(error.StaleS2ChildTransform, p.resumeChildren(rng));
    v.child_camera = camera;
    const pos = v.runtime.actors[r.target].position_q12;
    v.runtime.actors[r.target].position_q12[0] += 4096;
    try std.testing.expectError(error.StaleS2ChildTransform, p.resumeChildren(rng));
    v.runtime.actors[r.target].position_q12 = pos;
    const original_depth = p.depth.?.pass;
    p.depth.?.pass -= 1;
    try std.testing.expectError(error.StaleS2ChildTransform, p.resumeChildren(rng));
    p.depth.?.pass = original_depth;
    var other = prior;
    try std.testing.expectError(error.StaleS2ChildDraws, p.resumeChildren(&other));
    const key = v.runtime.actors[r.target].frame;
    v.runtime.actors[r.target].frame += 1;
    try std.testing.expectError(error.StaleS2ContactHost, p.resumeChildren(rng));
    v.runtime.actors[r.target].frame = key;
    try std.testing.expectEqualDeep(cells, p.cells.*);
    try std.testing.expectEqualDeep(prior, rng.*);
    const burst = try p.resumeChildren(rng);
    try std.testing.expect(std.meta.eql(burst.ticket, req.ticket) and burst.pass == 35 and burst.actor_lba == 90792 and burst.attachment.row == 0x318c and burst.attachment.attachment == 0x2f70 and std.meta.eql(burst.attachment.xy, [2]i8{ -8, -40 }));
    try std.testing.expectEqual(@as(u16, 126), burst.depth);
    try std.testing.expect(burst.before == 20 and burst.count == 3 and burst.next_pc == 0x350c4 + 66 and p.resource.reaction.hit.steps[v.runtime.actors[r.target].machine.?.pc].op == .spray);
    var expected = prior;
    for (burst.births(), 0..) |entry, i| {
        const cid = ([3]u8{ 5, 3, 3 })[i];
        try std.testing.expect(entry.script == cid and entry.source_pc == req.source_pc + 14 * i and entry.delay == ([3]u8{ 0, 4, 8 })[i] and entry.visual.row == ([3]u32{ 0x9fe4, 0x9ef4, 0x9ef4 })[i]);
        try std.testing.expectEqual([3]i16{ 122, -30, 32 }, entry.position);
        if (i == 0) try std.testing.expect(entry.visual.clip.frames.len == 5 and entry.visual.clip.frames[0].piece == 31 and entry.visual.clip.frames[4].piece == 35);
        if (i < accepted) {
            const index: i32 = @intCast(4 + i);
            try std.testing.expectEqual(index, @as(i32, entry.slot.?));
            const e = p.pool.managed[entry.slot.?].?.child.?;
            const angle = if (i == 0) @as(u32, 0) else ((@as(u32, try expected.next()) * 4097) >> 15) << 12;
            try std.testing.expect(entry.handle == p.cells[entry.slot.?].handle and p.cells[entry.slot.?].flags == 39 and e.angle_q12 == angle and e.visual == entry.visual and e.scale_q12 == 4096 and e.script == cid and entry.angle_q12 == angle);
            try std.testing.expectEqual(([3][2]i8{ .{ 0, 0 }, .{ -2, 2 }, .{ 2, -2 } })[i], e.offset);
        } else try std.testing.expect(entry.slot == null and entry.handle == null and entry.angle_q12 == null);
    }
    try std.testing.expectEqualDeep(expected, rng.*);
    try std.testing.expect(burst.after == rng.cursor and expected.cursor == prior.cursor + @as(usize, if (accepted >= 3) 2 else 0));
    try std.testing.expectError(error.S2ContactNotContinuable, p.resumeChildren(rng));
    try std.testing.expect(try p.pendingRecipientChild() == null and try p.takeMissRelease() == null and std.meta.eql(before, p.receipt.?));
    // Controlled graphics-owner passes only. Not scheduling a second P8 or
    // advancing the held op46. Original active bit clears one tail BEFORE
    // each handle is actually reusable, including both stored delays.
    for (1..33) |tick| {
        try p.pool.graphics();
        for (burst.births()) |entry| if (entry.slot) |slot| {
            const release = @as(usize, if (entry.script == 5) 15 else 23) + entry.delay + 1;
            const cell = p.cells[slot];
            try std.testing.expect(cell.flags == (if (tick < release - 1) @as(u16, 39) else 4));
            try std.testing.expect(cell.handle == (if (tick < release) entry.handle.? else 0));
        };
    }
    try std.testing.expectEqualDeep(cells[0..2].*, p.cells[0..2].*);
    try std.testing.expectEqualDeep(expected, rng.*);
    std.debug.print("S2 VB17 case {d}/3 accepted, registered BF seq36/6, actual JOI piece4 ({d},{d}) depth {d} born {any}; shared draws {d}:{x}->{d}:{x}, held P8 op46+{x}; cell release tails 16/28/32 if admitted\n", .{ accepted, burst.attachment.xy[0], burst.attachment.xy[1], burst.depth, burst.rows[0].position, prior.cursor, prior.bios_state.?, rng.cursor, rng.bios_state.?, burst.next_pc });
}

// The surrounding BC440 coordinator and other actors are deliberately scoped
// inputs; this is not an end-to-end gameplay-cursor or whole-frame receipt.
fn verifyMissReturn(p: *s2_research.contact.Contact, v: *s2_research.ko_playback.View, q: *acts.Actions, full: bool) !void {
    const prior = p.receipt.?;
    const ticket = p.ticket;
    const src = p.resource;
    try std.testing.expectError(error.UnboundS2ReturnCamera, p.resumeMiss());
    v.camera = .{ .flags = 0, .issuer = src.record.issuer };
    try std.testing.expectError(error.UnboundS2PartyPlaybackPass, p.resumeMiss());
    v.party_updates = true;
    const saved_active = p.resource.active;
    var legacy = saved_active.*;
    legacy.neutral_idle = null;
    p.resource.active = &legacy;
    try std.testing.expectError(error.UnboundS2RecipientIdle, p.resumeMiss());
    p.resource.active = saved_active;
    try std.testing.expect(q.records()[1].contact.issuer != src.record.issuer);
    const ai = &v.runtime.actors[src.record.issuer];
    const ar = &v.runtime.actors[src.record.target];
    const irow = &v.rows[src.record.issuer];
    const rrow = &v.rows[src.record.target];
    try p.resumeMiss();
    try std.testing.expectError(error.S2ContactNotContinuable, p.resumeMiss());
    v.selected.generation +%= 1;
    try std.testing.expectError(error.StaleS2PlaybackCoordinator, p.graphicsTail());
    // For the overlap control, the same enclosing view now points to the
    // genuine second list ticket. This pair must not release that other issuer.
    v.selected = if (full) q.records()[1].contact.origin else ticket;
    var seen: [3]bool = @splat(false);
    var handoff_at: ?usize = null;
    var reads: [2]?usize = @splat(null);
    while (p.callback < 200) {
        try std.testing.expect(try p.takeMissRelease() == null);
        try p.graphicsTail();
        if (p.callback == prior.callback) {
            ai.signals |= 2;
            try std.testing.expectError(error.UnownedS2ContactSignal, p.actorPass());
            ai.signals &= ~@as(u16, 2);
            v.party_updates = false;
            try std.testing.expectError(error.UnboundS2PartyPlaybackPass, p.actorPass());
            v.party_updates = true;
        }
        try p.actorPass();
        if (p.tail.?.issuer_halt != null) break;
        // BF274 does not accept a forged object bit with no P1 instruction.
        if (p.callback == prior.callback + 1) {
            ai.signals |= 4;
            try std.testing.expectError(error.UnownedS2ContactSignal, p.callbackPass());
            ai.signals &= ~@as(u16, 4);
        }
        if (rrow.program_id == 3) {
            // P3[35] successful reads precede its self-bit2 and the later 10-tick delay.
            if (ar.signals & 2 != 0 and reads[0] == null) reads[0] = p.callback;
            if (ar.machine.?.remaining == 10 and reads[1] == null) reads[1] = p.callback;
        }
        if (ai.signals & 4 != 0 and p.tail.?.return_at == null) {
            // D413C has its own current-camera owner, independent of the actor.
            v.camera.?.flags = 0x40000;
            try std.testing.expectError(error.UnboundS2ReturnCamera, p.callbackPass());
            try std.testing.expect(p.tail.?.return_at == null and irow.program_id == 1);
            v.camera.?.flags = 0;
        }
        try std.testing.expect(try p.callbackPass() == null);
        if (p.tail.?.return_at != null and handoff_at == null) {
            handoff_at = p.callback;
            try std.testing.expect(irow.program_id == 99 and ai.highlights & 1 != 0 and p.fixed_count == 2 and !ai.machine.?.halted and p.tail.?.target_halt == null and q.released_contacts == 0);
        }
        seen[0] = seen[0] or ar.animation == 12;
        seen[1] = seen[1] or rrow.program_id == 0;
        seen[2] = seen[2] or (ai.animation == 12 and ai.highlights & 1 == 0);
    }
    const halt_pc = ai.machine.?.pc;
    ai.machine.?.pc -= 1;
    try std.testing.expectError(error.StaleS2ContactHost, p.takeMissRelease());
    try std.testing.expect(q.released_contacts == 0);
    ai.machine.?.pc = halt_pc;
    const r = (try p.takeMissRelease()) orelse return error.ExpectedNativePairRelease;
    std.debug.print("S2 completed miss {s}: P1/P3 first@{d}, target reads={any}, P5@{d}, neutral@{d} src{x}, issuer halt@{d}, children={any}, coordinator_write={}\n", .{ if (full) "full" else "room", prior.callback, reads, r.return_at, r.target_halted_at, r.neutral_source.?, r.issuer_halted_at, p.fixed[0..p.fixed_count], r.coordinator_written });
    try std.testing.expect(seen[0] and seen[1] and seen[2] and reads[1] != null and r.return_at == handoff_at.? and r.return_at < r.target_halted_at and r.target_halted_at < r.issuer_halted_at and r.return_source == 0x46b80 and r.neutral_source == src.active.neutral_idle.?);
    try std.testing.expect(r.return_at == 101 and r.target_halted_at == 122 and r.issuer_halted_at == 139 and reads[0] == 85 and reads[1] == 102 and r.neutral_source == 0x68);
    // P1's two particles are gone and its slots may be reused. The two
    // newer P5 particles are still owned; local pair release doesn't erase them.
    try std.testing.expect((p.pool.managed[2] != null) == !full and (p.pool.managed[3] != null) == !full);
    try std.testing.expect(r.coordinator_written == !full and v.may_advance_record == !full and p.fixed_count == 4 and p.fixed[2].slot == p.fixed[0].slot and p.fixed[3].slot == p.fixed[1].slot and p.fixed[2].delay == 1 and p.fixed[3].delay == 5);
    try std.testing.expect(ar.highlights == 0 and ai.highlights == 0 and ai.machine.?.halted and ar.animation == 0 and rrow.program_id == 0 and ar.owner == src.record.target and rrow.status == prior.visual_status and rrow.amount == prior.visual_amount);
    try std.testing.expectEqual(@as([8]u16, @splat(0)), irow.scratch);
    try std.testing.expectEqual(@as([8]u16, @splat(0)), rrow.scratch);
    try std.testing.expectEqual(ai.home_q12, ai.position_q12);
    try std.testing.expectEqual(ar.home_q12, ar.position_q12);
    try std.testing.expectError(error.StaleS2ContactHost, p.takeMissRelease());
    try std.testing.expectError(error.S2ActorCallbackOrder, p.callbackPass());
    try std.testing.expectError(error.S2ActorCallbackOrder, p.graphicsTail());
}

fn verifyHitTail(p: *s2_research.contact.Contact, v: *s2_research.ko_playback.View, rng: anytype, delayed: bool) !void {
    const ph = s2_research.contact;
    const q = v.list;
    const receipt = p.receipt.?;
    const working = [2]u16{ q.people[0].hp, q.people[1].hp };
    const r = p.resource.record;
    const ri = &v.rows[r.issuer];
    const rt = &v.rows[r.target];
    v.registered_children = &q.b.child_bank.?;
    const birth = try p.resumeChildren(rng);
    const pc = birth.next_pc;
    try std.testing.expectEqual(@as(u32, 0x35106), pc);
    try std.testing.expectEqual(@as(usize, 22), rng.cursor);
    var b = ph.primitives.Bank.clear(q);
    v.effect_banks = &b;
    // Removing the material after the first three children must not trap,
    // move the parked opcode, take a second draw or undo an accepted child.
    const attached = q.b.child_bank;
    const after_children = rng.*;
    const parked = v.runtime.actors[r.target].machine.?.pc;
    q.b.child_bank = null;
    try std.testing.expectError(error.UnboundS2ChildBank, p.resumeHit(rng));
    try std.testing.expectEqualDeep(after_children, rng.*);
    try std.testing.expectEqual([3]usize{ 0, 0, 0 }, b.births);
    try std.testing.expectEqual(working, [2]u16{ q.people[0].hp, q.people[1].hp });
    try std.testing.expect(p.burst.?.count == 3 and p.effects == null and p.tail == null and q.released_contacts == 0 and v.runtime.actors[r.target].machine.?.pc == parked);
    q.b.child_bank = attached;
    try std.testing.expectError(error.UnboundS2ResidentEffects, p.resumeHit(rng));
    v.resident_fx = &q.b.child_bank.?.resident.?;
    v.effect_updates = true;
    v.camera = .{ .issuer = r.issuer, .flags = 0 };
    var abandoned = rng.*;
    try std.testing.expectError(error.StaleS2ChildDraws, p.resumeHit(&abandoned));
    var undo = rng.*;
    _ = try rng.next();
    try std.testing.expectError(error.StaleS2ChildDraws, p.resumeHit(rng));
    rng.* = undo;
    b.generation += 1;
    try std.testing.expectError(error.UnboundS2ResidentEffects, p.resumeHit(rng));
    b.generation -= 1;
    if (delayed) {
        // Twelve previously owned ordinary numbers, with authentic remaining
        // lifetimes. D0554 must refuse; natural expiry admits the next poll.
        for (&b.numbers, 0..) |*c, i| c.* = .{ .source = 0x1234, .amount = 0, .position = .{ 0, 0, 0 }, .scale = 4096, .remaining = if (i == 7) 2 else 50, .digits = .{ null, null, null, null, &v.resident_fx.?.digits[0] } };
    }
    try p.resumeHit(rng);
    try std.testing.expectError(error.S2ContactNotContinuable, p.resumeHit(rng));
    try std.testing.expectEqual([3]usize{ 12, 0, @intFromBool(!delayed) }, b.births);
    const after = rng.*;
    try std.testing.expect(after.cursor == 46 and p.callback == 35 and rt.amount == 13 and ri.program_id == 1 and rt.program_id == 99 and q.released_contacts == 0);
    for (b.strips[0..12]) |cell| {
        const x = cell.?;
        try std.testing.expect(x.source == pc and x.remaining == 10 and x.trail == 0 and std.meta.eql(x.position, birth.rows[0].position));
    }
    try std.testing.expect(b.strips[12] == null);
    try std.testing.expectEqual([3]i16{ 0, -22, -13 }, b.strips[0].?.outer);
    try std.testing.expectEqual([3]i16{ 0, -3, -2 }, b.strips[0].?.inner);
    try std.testing.expectEqual([2]i16{ 0, 4 }, b.strips[0].?.scatter);
    try std.testing.expectEqual([3]i16{ 0, 31, -39 }, b.strips[11].?.outer);
    try std.testing.expectEqual([2]i16{ -4, -4 }, b.strips[11].?.scatter);
    // A refused graphics borrow must not advance either drawable or bank.
    const shown = p.recipient_clip.?.remaining;
    const packed_rules = q.b.child_bank.?.resident;
    q.b.child_bank.?.resident = null;
    try std.testing.expectError(error.StaleS2EffectOwner, p.graphicsTail());
    q.b.child_bank.?.resident = packed_rules;
    try std.testing.expect(p.recipient_clip.?.remaining == shown and b.passes == 0 and rng.cursor == after.cursor);
    v.effect_updates = false;
    try std.testing.expectError(error.UnboundS2ResidentEffects, p.graphicsTail());
    try std.testing.expect(p.recipient_clip.?.remaining == shown and b.passes == 0);
    v.effect_updates = true;
    var other_bank = b;
    v.effect_banks = &other_bank;
    try std.testing.expectError(error.StaleS2EffectOwner, p.graphicsTail());
    v.effect_banks = &b;
    // Independent inclusive profile/angular and scatter samples, same stream
    // as the already issued list, not a copied tape for live computation.
    for (b.strips[0..12]) |c| {
        const a = (@as(u32, try undo.next()) * 4097) >> 15;
        const spin = (@as(u32, try undo.next()) * 4097) >> 15;
        try std.testing.expectEqual(@as(i16, @intCast(a)), c.?.angle);
        try std.testing.expectEqual(@as(u16, @intCast(spin)), c.?.spin);
    }
    try std.testing.expectEqualDeep(after, undo);
    var issued_num: ?usize = null;
    var first_tint: ?usize = null;
    var move_done: ?usize = null;
    const bdy = &v.runtime.actors[r.target];
    while (p.callback < 260) {
        if (b.births[2] > 0 and issued_num == null) {
            issued_num = p.callback;
            const num = b.numbers[if (delayed) @as(usize, 7) else 0].?;
            try std.testing.expect(num.source == 0x35118 and num.amount == 13 and num.scale == 4096 and num.remaining == 50 and std.meta.eql(num.position, birth.rows[0].position));
            try std.testing.expect(num.digits[2] == null and num.digits[3] == &v.resident_fx.?.digits[1] and num.digits[4] == &v.resident_fx.?.digits[3]);
        }
        try p.graphicsTail();
        try std.testing.expectError(error.S2ActorCallbackOrder, p.graphicsTail());
        if (b.passes == 18) try std.testing.expect(b.strips[0] != null and b.strips[0].?.trail == 2);
        if (b.passes == 19) try std.testing.expect(b.strips[0] == null);
        try p.actorPass();
        if (rt.tint != null and first_tint == null) first_tint = p.callback;
        if (first_tint != null and bdy.movement == null and move_done == null) move_done = p.callback;
        if (p.tail.?.issuer_halt != null) break;
        try std.testing.expect(try p.callbackPass() == null);
    }
    const got = (try p.takePairRelease()) orelse return error.MissingS2HitRelease;
    try std.testing.expectError(error.StaleS2ContactHost, p.takePairRelease());
    try std.testing.expect(issued_num == if (delayed) @as(usize, 37) else 35);
    try std.testing.expect(first_tint == if (delayed) @as(usize, 37) else 36);
    try std.testing.expect(move_done == if (delayed) @as(usize, 68) else 67);
    try std.testing.expect(got.return_at == 67 and got.issuer_halted_at == 110 and got.target_halted_at == if (delayed) @as(usize, 70) else 69);
    try std.testing.expect(got.ticket.owner == q and got.ticket.index == p.ticket.index and got.return_source == 0x35070 and got.coordinator_written and v.may_advance_record and q.released_contacts == 1 and q.observed_nodes == 0);
    try std.testing.expectEqualDeep(after, rng.*);
    try std.testing.expect(std.meta.eql(receipt, p.receipt.?));
    try std.testing.expectEqual(working, [2]u16{ q.people[0].hp, q.people[1].hp });
    try std.testing.expect(rt.tint == null and std.meta.eql(rt.object_offset, [2]i16{ 0, 0 }) and rt.program_id == 0 and v.runtime.actors[r.issuer].highlights == 0 and q.phase == .list_exhausted);
    std.debug.print("VB17 native ordinary HIT: digit_full={} real P8 op46 {x} twelve rows; 22→{d}:{x}, original displayed 13 number at {any}, tint {any}, motion end {any}, P5 at {d} target halt {d} issuer halt {d}. One pair only, HP {any}.\n", .{ delayed, pc, rng.cursor, rng.bios_state.?, issued_num, first_tint, move_done, got.return_at, got.target_halted_at, got.issuer_halted_at, working });
}

test "real VD06 plain recipient owns distinct 32-row strip and plume families including full replacement and plume tail draws" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, "SUIKODEN_TEST_S2_PROGRAM_FORMATIONS");
    defer pkg.close(io);
    var files = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer files.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var loaded = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    const original_vd = try files.readFileAlloc(io, "areas/VD06.BIN", a, .limited(1024 * 1024));
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(original_vd, &sha, .{});
    try std.testing.expectEqualStrings("2f126a2304ed0100327455a9124c5571a07ec1eb22192dde53fa853742dbc3d5", &std.fmt.bytesToHex(sha, .lower));
    const catalog = loaded.value.s2_ordinary_formations.?;
    const s = try Sources.read(a, actors);
    const pow = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, files, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    var f = try FightSample.init(catalog, 3, 5, 1, 26);
    const seed = f.live[0].ref;
    try std.testing.expect(seed.ordinal == 4 and seed.formation == 0x38110 and seed.local_id == 2 and seed.profile == 0x3fbe8);
    const party = [2]forms.PartyTarget{ try armedHuman(&s, pow, 1, 1), try armedHuman(&s, pow, 80, 4) };
    var q: acts.Actions = .{};
    try prepareListForVisit(&q, &f, .{ null, null }, party, s.all, fst, false, 403, 0);
    const e = f.bound.area.enemies[(try f.bound.encounter.at(seed.ordinal)).slots[seed.physical].?.profile];
    const plan = e.programs.?.recipient_program.?;
    try std.testing.expectEqual(@as(u32, 0x3fe64), plan.program);
    const spray = for (plan.steps) |st| {
        if (st.op == .spray) break st;
    } else return error.MissingS2Spray;
    const plume = for (plan.steps) |st| {
        if (st.op == .plume) break st;
    } else return error.MissingS2Plume;
    const pc1 = plan.program + 2 * @as(u32, spray.word);
    const pc2 = plan.program + 2 * @as(u32, plume.word);
    const actual = [_]u16{ 48, 16, 0, 1, 64, 32 };
    for (actual, 0..) |v, i| try std.testing.expectEqual(v, std.mem.readInt(u16, original_vd[pc2 + 2 * i ..][0..2], .little));
    try std.testing.expect(pc1 == 0x3feba and pc2 == pc1 + 18 and std.mem.readInt(u16, original_vd[pc1..][0..2], .little) == 46);
    const rules = &q.b.child_bank.?.resident.?;
    var corrupt = rules.*;
    corrupt.plumes[0][0].high += 1;
    try std.testing.expectError(error.UnboundS2ResidentEffects, corrupt.validate());
    var old = q.b.child_bank.?;
    old.resident = null;
    try old.validate();
    var bank = s2_research.contact.primitives.Bank.clear(&q);
    // Clinical material/allocator witness on a separately chosen legal
    // cursor and controlled world point; not a performed VD06 contact.
    const pt = [3]i16{ -80, 17, -4 };
    const before = f.cursor.cursor;
    var other = f.cursor;
    try std.testing.expectError(error.StaleS2EffectOwner, bank.plume(rules, pc2, plume.op.plume, pt, &other));
    try bank.spray(rules, pc1, spray.op.spray, pt, &f.cursor);
    try bank.plume(rules, pc2, plume.op.plume, pt, &f.cursor);
    try std.testing.expect(f.cursor.cursor - before == 56 and bank.births[0] == 12 and bank.births[1] == 16 and q.count == 0 and q.released_contacts == 0);
    for (bank.plumes[0..16]) |x| try std.testing.expect(x.?.source == pc2 and x.?.palette == 1 and x.?.remaining == 32 and std.meta.eql(x.?.position, pt));
    try std.testing.expect(bank.strips[0].?.source == pc1 and bank.strips[12] == null and bank.plumes[16] == null);
    // Independently apply the original u15 recurrence and table endpoints.
    var word = other.bios_state.?;
    for (0..24) |_| {
        _ = feedbackOracleDraw(&word);
    }
    for (bank.plumes[0..16]) |x| {
        const a0: i32 = -128 + @as(i32, @intCast((feedbackOracleDraw(&word) * 641) >> 15));
        const a1: i32 = -512 + @as(i32, @intCast((feedbackOracleDraw(&word) * 1025) >> 15));
        try std.testing.expectEqual([2]i16{ @intCast(a0), @intCast(a1) }, x.?.angles);
    }
    try std.testing.expectEqual(word, f.cursor.bios_state.?);
    const born = f.cursor.cursor;
    var extinct: u32 = 0;
    for (0..16) |i| {
        if ((feedbackOracleDraw(&word) * 101) >> 15 < 8) extinct |= @as(u32, 1) << @intCast(i);
    }
    try bank.particleTail(&f.cursor);
    var gone: u32 = 0;
    for (bank.plumes[0..16], 0..) |x, i| {
        if (x == null) gone |= @as(u32, 1) << @intCast(i) else try std.testing.expect(x.?.remaining == 31);
    }
    try std.testing.expect(extinct != 0 and gone == extinct and f.cursor.cursor - born == 16 and word == f.cursor.bios_state.?);
    // Coherent full-bank fallback: signed strip counter / unsigned plume
    // counter. Keep all real repeated source operands: never reroll/drop.
    const st = bank.strips[0].?;
    const pl = for (bank.plumes) |x| {
        if (x) |val| break val;
    } else return error.MissingLivePlume;
    for (&bank.strips) |*x| {
        x.* = st;
        x.*.?.remaining = 0;
    }
    bank.strips[9].?.remaining = -1;
    for (&bank.plumes) |*x| {
        x.* = pl;
        x.*.?.remaining = 0;
    }
    bank.plumes[11].?.remaining = 4;
    const end = f.cursor.cursor;
    const shift = [3]i16{ 1, 2, 3 };
    try bank.spray(rules, pc1, spray.op.spray, shift, &f.cursor);
    try bank.plume(rules, pc2, plume.op.plume, shift, &f.cursor);
    for (bank.strips, 0..) |x, i| try std.testing.expect(x.?.remaining == if (i == 9) @as(i16, 10) else 0);
    for (bank.plumes, 0..) |x, i| try std.testing.expect(x.?.remaining == if (i == 11) @as(u8, 32) else 0);
    try std.testing.expect(f.cursor.cursor - end == 56 and q.count == 0 and q.released_contacts == 0);
    std.debug.print("VD06/1 original ordinal4 P8 {x}: op46×12 + op48×16 = 56 shared draws; first enabled plume tail +16, extinguished 0x{x}; full banks replace rows 9/11, no contact/HP claim.\n", .{ plan.program, extinct });
}
fn feedbackOracleDraw(word: *u32) u32 {
    word.* = word.* *% 0x41c64e6d +% 12345;
    return (word.* >> 16) & 0x7fff;
}

test "native resident list consumes distinct original enemy hit and miss lists with the one actor and effect owner" {
    try runResidentCases(.first_list);
}
test "normal SEC status sheet and fresh manual commands produce new numerical records on two distinct source formations" {
    try runResidentCases(.second_input);
}
test "real second lists publish each current party knockout before native loss admission" {
    try runResidentCases(.defeat_request);
}
test "actual resident loss callbacks fade and write the two defeated physical party members, without returning from battle" {
    try runResidentCases(.defeat_callback);
}
const loss_handoff = @import("s2_loss_handoff.zig");
const ResidentScope = enum { first_list, second_input, defeat_request, defeat_callback };
fn runResidentCases(scope: ResidentScope) !void {
    return runResidentCasesObserved(scope, null);
}
pub fn observeLossCapture(observer: loss_handoff.Observer) !void {
    return runResidentCasesObserved(.defeat_callback, observer);
}
fn runResidentCasesObserved(scope: ResidentScope, observer: ?loss_handoff.Observer) !void {
    const want_menu = scope != .first_list;
    const want_loss = scope == .defeat_request or scope == .defeat_callback;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var pkg = try dir(a, if (want_loss) "SUIKODEN_TEST_S2_DEFEAT_FORMATIONS" else if (want_menu) "SUIKODEN_TEST_S2_COMMAND_FORMATIONS" else "SUIKODEN_TEST_S2_RESIDENT_FORMATIONS");
    defer pkg.close(io);
    var actors = try dir(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS");
    defer actors.close(io);
    var overlays = try dir(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS");
    defer overlays.close(io);
    var loaded = try battle.load(std.testing.allocator, try pkg.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer loaded.deinit();
    const s = try Sources.read(a, actors);
    const pow = try original(a, actors, "TABLE.BIN", "b6ad6f3e54b267a7702ece599e034396c9d51666bdca2d2393c0de75076d4d15");
    const fst = try original(a, overlays, "BP0_FST.BIN", "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2");
    const slus = try overlays.readFileAlloc(io, "max_slus.bin", a, .limited(2 * 1024 * 1024));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(slus, &digest, .{});
    try std.testing.expectEqualStrings("7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1", &std.fmt.bytesToHex(digest, .lower));
    if (want_loss) {
        const base = std.mem.readInt(u32, slus[24..28], .little) - 2048;
        for ([_]u16{ 38, 1, 0, 1, 12, 3, 40, 0, 0, 8, 38, 0, 0, 1, 1, 0 }, 0..) |word, i| {
            const pc = 0x800ee6b8 - base + 2 * i;
            try std.testing.expectEqual(word, std.mem.readInt(u16, slus[pc..][0..2], .little));
        }
        for ([_][2]u32{ .{ 0x800bac20, 0xa05027c0 }, .{ 0x800c9dcc, 0x0c0325e9 }, .{ 0x800c9de8, 0xa043006a }, .{ 0x800bbfc4, 0x90622177 }, .{ 0x800bc00c, 0x90622172 }, .{ 0x800bc01c, 0x8c622190 }, .{ 0x800bc038, 0x0c02bdc1 }, .{ 0x800bc044, 0x0c023c1d }, .{ 0x800bc054, 0x906427c0 }, .{ 0x800bc05c, 0x0c024b09 } }) |r|
            try std.testing.expectEqual(r[1], std.mem.readInt(u32, slus[r[0] - base ..][0..4], .little));
    }
    var handoff_inputs: ?loss_handoff.Inputs = if (scope == .defeat_callback) try loss_handoff.Inputs.fromOriginal(a, s.all, slus, overlays) else null;
    if (handoff_inputs) |*bound| bound.observer = observer;
    const ko = s2_research.ko_playback;
    const ph = s2_research.contact;
    const ah = battle.actor_host;
    const Resident = s2_research.resident_list;
    const party = [2]forms.PartyTarget{ try armedHuman(&s, pow, 1, 1), try armedHuman(&s, pow, 80, 2) };
    const Case = enum { vb17, vc02, vb17_critical, vc02_without_sec };
    var legacy_dir = try dir(a, "SUIKODEN_TEST_S2_PROGRAM_FORMATIONS");
    defer legacy_dir.close(io);
    var legacy = try battle.load(std.testing.allocator, try legacy_dir.readFileAlloc(io, "battle/trial.zon", a, .limited(16 * 1024 * 1024)));
    defer legacy.deinit();
    for ([_]Case{ .vb17, .vc02, .vb17_critical, .vc02_without_sec }) |site| {
        if (want_menu and site != .vb17 and site != .vc02) continue;
        const vb = site == .vb17 or site == .vb17_critical;
        const critical = site == .vb17_critical;
        var f = try FightSample.init(loaded.value.s2_ordinary_formations.?, if (vb) 1 else 2, if (vb) 16 else 1, 1, if (critical) 123 else if (vb) 47 else 2);
        var q: acts.Actions = .{};
        try prepareListForVisit(&q, &f, .{ null, null }, party, s.all, fst, false, 219, 0);
        while (try q.step(try q.ticket(), &f.cursor)) |row| {
            if (q.phase == .require_knockout_observer) try std.testing.expect((try q.observeKnockout(row, &f.cursor)).len == 0);
        }
        try verifyResidentMaterial(a, overlays, vb, &q);
        const initial = f.cursor;
        const hp = [2]u16{ q.people[0].hp, q.people[1].hp };
        try std.testing.expect(q.phase == .list_exhausted and q.count == if (vb) @as(usize, 3) else 2);
        try std.testing.expectEqual(@as(usize, if (vb) 22 else 13), initial.cursor);
        try std.testing.expectEqual(@as(u32, if (critical) 0x9825ef9d else if (vb) 0x52127eb1 else 0xb0dc9567), initial.bios_state.?);
        try std.testing.expectEqual(if (critical) [2]u16{ 0, 7 } else [2]u16{ if (vb) 11 else 24, 20 }, hp);
        const n = @as(usize, q.n) + q.m;
        const ground = q.b.area.ground(q.b.encounter.*).?;
        const shot = ground.default_shot.?;
        try std.testing.expectEqual([9]i16{ 1120, 0, -808, 4096, 4096, 4096, 0, 0, 50 }, shot.channels);
        var bodies: [12]ah.Actor = undefined;
        var rows: [12]ko.Row = undefined;
        const variant = try q.b.encounter.at(f.live[0].ref.ordinal);
        for (rows[0..n], bodies[0..n], 0..) |*r, *b, i| {
            r.* = .{ .identity = if (i < 2) .{ .party = party[i].cid } else .{ .enemy = q.enemies[i - 2].ref }, .flags = 3, .status = 0, .amount = 0, .scratch = @splat(0), .depth_inputs = .{ .bias = 0, .fixed = 0 } };
            var pos: [3]i32 = undefined;
            if (i < 2) {
                // Retail C7188 source positions, with both real current party slots.
                const base = std.mem.readInt(u32, slus[24..28], .little);
                const xy: usize = 0x800ee490 - base + 0x800 + 6 * @as(usize, party[i].defender.actor.formation_slot);
                for (&pos, 0..) |*p, j| p.* = std.mem.readInt(i16, slus[xy + 2 * j ..][0..2], .little);
                pos[0] += 170;
            } else pos = variant.slots[q.enemies[i - 2].ref.physical].?.position;
            pos[2] += try ground.at(pos[0], pos[1]);
            for (&pos) |*p| p.* <<= 12;
            b.* = ah.Actor.anchor(pos, pos, null);
        }
        var runtime: ah.Runtime = .{ .actors = bodies[0..n] };
        var cells: [24]ko.Particle = @splat(.{ .flags = 0, .handle = 0 });
        var pool = ph.FixedPool{ .cells = &cells };
        var banks = ph.primitives.Bank.clear(&q);
        var camera = try ph.attachment.camera.ActorController.init(.{ .angles = .{ 1120, 0, -808 }, .scale = .{ 4096, 4096, 4096 }, .focus = .{ 0, 0, 50 }, .translation = .{ 0, 0, 1024 } });
        var view = ko.View{ .list = &q, .selected = q.records()[0].contact.origin, .runtime = &runtime, .rows = rows[0..n], .particles = &cells, .camera = .{ .issuer = -1, .flags = 0 }, .child_camera = &camera, .registered_children = &q.b.child_bank.?, .resident_fx = &q.b.child_bank.?.resident.?, .effect_banks = &banks, .effect_updates = true, .enemy_updates = true, .party_updates = true };
        const runner = try a.create(Resident);
        runner.* = .{};
        // Explicit reachable clinical priors; do not assert these are the
        // exact actor PCs of a cold story run through the previous pilot.
        var prior: [12]Resident.Prior = @splat(.{ .program = 0, .elapsed = 0 });
        const fresh = q.b;
        const old = legacy.value.s2_ordinary_formations.?.findDiagnostic(if (vb) 1 else 2, if (vb) 16 else 1, 1).?;
        q.b = old;
        try std.testing.expectError(error.UnboundS2DefaultShot, runner.bind(&view, &pool, &f.cursor, &camera, prior[0..n], 0));
        q.b = fresh;
        prior[0].elapsed = 400;
        try std.testing.expectError(error.UnboundS2ResidentPrior, runner.bind(&view, &pool, &f.cursor, &camera, prior[0..n], 0));
        prior[0].elapsed = 0;
        prior[1].program = 10;
        try std.testing.expectError(error.UnboundS2ResidentIdle, runner.bind(&view, &pool, &f.cursor, &camera, prior[0..n], 0));
        try std.testing.expect(runner.anchor == null and q.playback_owner == null and banks.passes == 0 and bodies[0].machine == null);
        prior[1].program = 0;
        try runner.bind(&view, &pool, &f.cursor, &camera, prior[0..n], 0);
        // Actual cold bag contents; use different physical slots for VC02 to
        // show the native sort mutates the borrowed current bag, not a shadow.
        var bag: forms.second_pilot.Bag = .{};
        bag.slots[if (vb) 0 else 8] = .{ .item = 1, .item_type = 6 };
        bag.slots[if (vb) 1 else 3] = .{ .item = 1, .item_type = 6 };
        bag.slots[if (vb) 2 else 0] = .{ .item = 6, .item_type = 2 };
        const before_bag = bag;
        // Explicit clinical loader/timer priors, no inferred cold title,
        // prior BF_DAT read, host CD latency, or natural campaign roster.
        const current = Resident.ContinueInput{ .visit = 31, .bag = &bag, .io_request = 0, .io_program = 0, .durations = .{ 0, 0, 0 } };
        if (!critical) {
            var engaged = current;
            engaged.io_program = 3;
            try std.testing.expectError(error.UnboundS2PriorOverlay, runner.attachContinuation(engaged));
            if (site == .vc02_without_sec) q.b.continuation = null;
            try runner.attachContinuation(current);
            try std.testing.expectError(error.StaleS2SecondPilot, runner.attachContinuation(current));
        }
        try std.testing.expectError(error.StaleS2ResidentFrame, runner.advance(2));
        view.enemy_updates = false;
        try std.testing.expectError(error.UnboundS2ResidentPass, runner.advance(1));
        view.enemy_updates = true;
        const duplicate = try a.create(Resident);
        duplicate.* = runner.*;
        try std.testing.expectError(error.StaleS2ResidentList, duplicate.advance(1));
        try std.testing.expectEqualDeep(initial, f.cursor);
        if (critical) {
            try std.testing.expect(q.records()[0].contact.kind == .critical and q.records()[0].contact.after.hp == 0);
            while (runner.stage != .dispatch and runner.ordinal < 40) try runner.advance(runner.ordinal + 1);
            try std.testing.expect(runner.stage == .dispatch);
            // The actual critical/party KO is numeric, not a plain P8 or a victory.
            try std.testing.expectError(error.UnboundS2ResidentNode, runner.advance(runner.ordinal + 1));
            const held = f.cursor;
            try std.testing.expectError(error.StaleS2ResidentFrame, runner.advance(runner.ordinal + 1));
            try std.testing.expectEqualDeep(held, f.cursor);
            try std.testing.expect(runner.stage == .held and runner.traces[0].?.started == null and q.contact_nodes == 0 and q.released_contacts == 0 and cells[0].handle == 0);
            continue;
        }
        while (runner.stage != .before_disposal and runner.ordinal < 1200) {
            runner.advance(runner.ordinal + 1) catch |e| {
                std.debug.print("resident VB17={} failed frame {} stage {s} error {} qnext {} completed {x} tickets ", .{ vb, runner.ordinal + 1, @tagName(runner.stage), e, runner.next, q.released_contacts });
                for (runner.traces[0..q.count]) |t| if (t) |z| std.debug.print("[{} {any} {any} {any} {any} {any}]", .{ z.popped, z.started, z.pose, z.returned, z.recipient_done, z.issuer_done });
                std.debug.print("\n", .{});
                return e;
            };
        }
        try std.testing.expect(runner.stage == .before_disposal and runner.next == q.count and runner.ordinal == runner.drained_at.? + 29 and runner.delay == 1);
        try std.testing.expect(q.contact_nodes == (@as(u30, 1) << @intCast(q.count)) - 1 and q.released_contacts == q.contact_nodes and q.observed_nodes == 0);
        for (q.records(), runner.traces[0..q.count], 0..) |node, t, i| {
            const tr = t.?;
            const r = node.contact;
            try std.testing.expect(std.meta.eql(tr.origin, r.origin) and tr.origin.index == i and tr.popped < tr.started.? and tr.started.? < tr.pose.? and tr.pose.? < tr.returned.? and tr.issuer_done.? <= tr.released.? and tr.recipient_done.? <= tr.released.?);
            std.debug.print("source list {s} {d}>{d}:{s}/{d}: pop {d}, start {d}, pose {d}, P5 {d}, recipient/issuer halt {d}/{d}, release {d}\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", r.issuer, r.target, @tagName(r.kind), r.amount, tr.popped, tr.started.?, tr.pose.?, tr.returned.?, tr.recipient_done.?, tr.issuer_done.?, tr.released.? });
        }
        // Same-side records overlap independent actors, but record 3 in
        // VB17 cannot take Riou until record 2 actually relinquished him.
        if (vb) try std.testing.expect(runner.traces[2].?.started == runner.traces[1].?.recipient_done and runner.traces[2].?.started.? < runner.traces[1].?.issuer_done.?);
        try std.testing.expect(runner.traces[q.count - 1].?.issuer_done.? > runner.drained_at.? and runner.traces[q.count - 1].?.issuer_done.? <= runner.ordinal);
        try std.testing.expectEqual(@as(u32, if (vb) 208 else 167), runner.drained_at.?);
        try std.testing.expectEqual(@as(u32, if (vb) 223 else 183), runner.traces[q.count - 1].?.released.?);
        for (bodies[0..n], rows[0..n]) |b, r| try std.testing.expect(b.highlights == 0 and r.flags & 3 == 3 and !b.machine.?.halted);
        var live: u8 = 0;
        for (pool.managed, 0..) |m, idx| if (m) |life| {
            const last = &runner.contacts[q.count - 1];
            const emission = last.fixed[last.fixed_count - 1];
            try std.testing.expect(emission.slot == @as(u8, @intCast(idx)) and emission.script == 1 and emission.delay == 5 and life.child == null and life.delay == 0 and life.remaining == 2 and cells[idx].flags == 3 and cells[idx].handle == life.handle);
            live += 1;
        };
        try std.testing.expectEqual(@as(u8, 1), live); // original P5 particle is NOT discarded when its actor halts
        for (banks.plumes) |m| try std.testing.expect(m == null);
        for (banks.strips) |m| try std.testing.expect(m == null);
        for (banks.numbers) |m| try std.testing.expect(m == null);
        try std.testing.expect(banks.passes == runner.ordinal and pool.passes == runner.ordinal and runner.shots == q.count + 1);
        var idle: usize = 0;
        for (runner.idle_draws) |v| idle += v;
        try std.testing.expect(runner.traces[0].?.popped == 21 and runner.traces[0].?.started.? == 22 and runner.traces[1].?.started.? < runner.traces[0].?.released.?);
        try std.testing.expectEqual(initial.cursor + idle + @as(usize, if (vb) 26 else 0), f.cursor.cursor);
        var word = initial.bios_state.?;
        for (initial.cursor..f.cursor.cursor) |_| {
            _ = feedbackOracleDraw(&word);
        }
        try std.testing.expectEqual(word, f.cursor.bios_state.?);
        try std.testing.expectEqual(@as(u32, if (vb) 0x72acd193 else 0x45932103), word);
        try std.testing.expectEqual(hp, [2]u16{ q.people[0].hp, q.people[1].hp });
        try std.testing.expectEqual([3]usize{ if (vb) 12 else 0, 0, if (vb) 1 else 0 }, banks.births);
        const end_draw = f.cursor;
        try std.testing.expectError(error.StaleS2ResidentFrame, runner.advance(runner.ordinal + 1));
        try std.testing.expectEqualDeep(end_draw, f.cursor);
        std.debug.print("resident {s} native list contact masks {x}/{x}, held before disposal at {d}; idle draws {any}; actual camera requests {d}; native stream {d}:{x}; working HP {any}, before disposal or field.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", q.contact_nodes, q.released_contacts, runner.ordinal, runner.idle_draws[0..n], runner.shots, f.cursor.cursor, word, hp });
        const old_ticket = runner.traces[0].?.origin;
        const captured_uses = q.uses;
        const positions = [2]u8{ q.people[0].defender.actor.formation_slot, q.people[1].defender.actor.formation_slot };
        const frames = runner.ordinal;
        const issued_count = q.count;
        const ns = &runner.continuation.?;
        try std.testing.expect(ns.lease.owner == @as(*anyopaque, @ptrCast(runner)) and ns.freed == null);
        if (site != .vc02_without_sec) {
            try std.testing.expect(ns.submitted.? < ns.loaded.? and ns.loaded.? < ns.initialized.? and ns.initialized.? < runner.drained_at.?);
            try std.testing.expectEqual(@as(u64, 31), ns.lease.visit);
            var copied_read = ns.read.?;
            try std.testing.expect(!ns.resource.?.isCompletedFor(&copied_read, ns.lease));
            var stale_lease = ns.lease;
            stale_lease.issue += 1;
            try std.testing.expect(!ns.resource.?.isCompletedFor(&ns.read.?, stale_lease));
        } else try std.testing.expect(ns.resource == null and ns.initialized == null and ns.read == null);
        try std.testing.expectError(error.StaleS2ResidentFrame, runner.continueRound(frames + 2));
        q.released_contacts &= ~@as(u30, 1);
        try std.testing.expectError(error.StaleS2ResidentList, runner.continueRound(frames + 1));
        q.released_contacts |= 1;
        q.list[0].contact.amount += 1;
        try std.testing.expectError(error.StaleS2ResidentList, runner.continueRound(frames + 1));
        q.list[0].contact.amount -= 1;
        try std.testing.expectError(error.StaleS2SecondPilot, ns.main(runner, frames + 1));
        try std.testing.expectError(error.StaleS2SecondPilot, ns.poll(runner, frames + 1));
        try std.testing.expectError(error.StaleS2SecondPilot, ns.afterSprites(runner, frames + 1));
        try std.testing.expect(runner.ordinal == frames and pool.passes == frames and ns.freed == null and q.count == issued_count);
        try std.testing.expectEqualDeep(end_draw, f.cursor);
        try runner.continueRound(frames + 1);
        try std.testing.expect(q.count == 0 and q.records().len == 0 and runner.current == null and ns.freed == frames + 1 and ns.freed_nodes == issued_count and ns.freed_effects == issued_count and q.phase == .disposed);
        try std.testing.expectError(error.StaleS2ActionFrame, q.incomingPrograms(old_ticket));
        try std.testing.expectError(error.S2ActionListHeld, q.ticket());
        try std.testing.expectError(error.UnboundS2ListDisposal, runner.continueRound(frames + 2));
        try std.testing.expect(ns.prepared == null and q.choices[0].? == .defend and q.choices[1].? == .defend);
        try std.testing.expectEqualDeep(before_bag, bag);
        var surviving: u8 = 0;
        for (pool.managed) |m| if (m) |life| {
            try std.testing.expect(life.remaining == 1);
            surviving += 1;
        };
        try std.testing.expectEqual(@as(u8, 1), surviving); // HP & real particle lifetime never restart at disposal
        if (site == .vc02_without_sec) {
            // No fake read on an old package, but it is not a pause button:
            // the real neutral actor cadence still owns the shared cursor.
            while (f.cursor.cursor == end_draw.cursor and runner.ordinal < frames + 200) try runner.advance(runner.ordinal + 1);
            try std.testing.expect(f.cursor.cursor > end_draw.cursor);
            var blank_word = end_draw.bios_state.?;
            for (end_draw.cursor..f.cursor.cursor) |_| {
                _ = feedbackOracleDraw(&blank_word);
            }
            try std.testing.expectEqual(blank_word, f.cursor.bios_state.?);
            try std.testing.expect(ns.phase == .wait_pilot and ns.read == null and ns.selected == null and ns.round == 1 and ns.fresh_commands == null and q.phase == .disposed and q.records().len == 0);
            try std.testing.expectEqualDeep(before_bag, bag);
            continue;
        }
        while (ns.armed == null and runner.ordinal < frames + 15) try runner.advance(runner.ordinal + 1);
        try std.testing.expect(ns.phase == .needs_menu_and_sheet and ns.nested == .status_material and ns.selected == frames + 2 and ns.fresh_commands == frames + 3 and ns.prepared == frames + 4 and ns.armed == frames + 5);
        for (ns.pending[0..n]) |z| try std.testing.expect(z != null and z.?.command == 255 and z.?.target == 255 and z.?.option == 0 and z.?.flags == 0 and z.?.modifier == 0);
        for (pool.managed) |m| try std.testing.expect(m == null);
        try std.testing.expect(ns.before[0] == if (vb) @as(u8, 20) else 0);
        try std.testing.expect(ns.round == 2 and ns.after[0] == 0 and ns.after[1] == 0 and q.phase == .second_prepared and q.choices[0] == null and q.choices[1] == null);
        for (q.people[0..q.n], rows[0..q.n], positions) |m, r, pos| try std.testing.expect(m.defender.actor.status == 0 and r.status == 0 and m.defender.actor.formation_slot == pos);
        try std.testing.expectEqualDeep(captured_uses, q.uses);
        try std.testing.expectEqual(hp, [2]u16{ q.people[0].hp, q.people[1].hp });
        try std.testing.expect(bag.slots[0].?.item == 1 and bag.slots[1].?.item == 1 and bag.slots[2].?.item == 6 and bag.slots[8] == null);
        var all_idle: usize = 0;
        for (runner.idle_draws) |v| all_idle += v;
        try std.testing.expectEqual(initial.cursor + all_idle + @as(usize, if (vb) 26 else 0), f.cursor.cursor);
        var continued_word = end_draw.bios_state.?;
        for (end_draw.cursor..f.cursor.cursor) |_| {
            _ = feedbackOracleDraw(&continued_word);
        }
        try std.testing.expectEqual(continued_word, f.cursor.bios_state.?);
        const final_word = f.cursor;
        const at = runner.ordinal;
        try std.testing.expectError(error.UnboundS2SecondRoundPresentation, runner.advance(at + 1));
        try std.testing.expectError(error.S2ActionListHeld, q.ticket());
        try std.testing.expect(ns.armed == at and runner.ordinal == at and q.records().len == 0);
        try std.testing.expectEqualDeep(final_word, f.cursor);
        std.debug.print("successor {s}: SEC109 submit/return/init {?}/{?}/{?}, free {d} target rows/nodes at {?}, select/new commands/round 2/flag20 {?}/{?}/{?}/{?}, HP {any}, meter {d}->{d}, draw {d}:{x}; requires real menu/status sheet; zero new commands.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", ns.submitted, ns.loaded, ns.initialized, ns.freed_nodes, ns.freed, ns.selected, ns.fresh_commands, ns.prepared, ns.armed, hp, ns.before[0], ns.after[0], f.cursor.cursor, f.cursor.bios_state.? });
        // Explicitly require original resources in the separate positive lane.
        if (want_menu) try verifySecondInput(a, pkg, runner, &bag, old_ticket, vb, want_loss, if (handoff_inputs) |*inputs| inputs else null);
    }
}

fn verifySecondInput(a: A, pkg: std.Io.Dir, runner: *s2_research.resident_list, bag: *forms.second_pilot.Bag, old: acts.Ticket, vb: bool, want_loss: bool, loss_inputs: ?*const loss_handoff.Inputs) !void {
    const sheet = forms.second_pilot.sheet;
    const q = runner.source;
    const ns = &runner.continuation.?;
    const pilot = if (q.b.continuation) |*p| p else return error.UnboundS2SecondPilot;
    const manifest = if (pilot.status_sheet) |*m| m else return error.UnboundS2StatusSheet;
    const initial_bag = bag.*;
    const initial_hp = [2]u16{ q.people[0].hp, q.people[1].hp };
    const initial_uses = q.uses;
    const initial_draw = runner.draws.cursor;
    const initial_word = runner.draws.bios_state.?;
    const old_list = runner.traces;
    var battle_dir = try pkg.openDir(io, "battle", .{});
    defer battle_dir.close(io);
    const ready_words = try sheet.Ready.load(manifest, io, battle_dir, a);
    var surface = try @import("s2_status_vram").PsxVram.init(a);
    // Already-occupied real portable backing. Keep ready_words occupied page
    // 0 and CLUTs 0/2 intact; allocate, read back and release only our own.
    var backing = sheet.Backing{ .surface = .words(&surface), .occupied_pages = .{ 1, 0, 0 }, .occupied_cluts = .{ 5, 0, 0, 0, 0 }, .owner = runner, .visit = ns.lease.visit, .generation = q.generation };
    surface.setWord(0, 0, 0x1234);
    const base_pages = backing.occupied_pages;
    const base_cluts = backing.occupied_cluts;
    const in = s2_research.resident_list.MenuInput{ .sheet = &ready_words, .backing = &backing, .flow_flags = 0x20 };
    var bad = in;
    bad.flow_flags |= 0x800;
    try std.testing.expectError(error.UnboundS2SecondFlow, runner.attachMenu(bad));
    var claimed = manifest.*;
    var exchanged = ready_words;
    exchanged.manifest = &claimed;
    bad = in;
    bad.sheet = &exchanged;
    try std.testing.expectError(error.UnboundS2SecondMenu, runner.attachMenu(bad));
    backing.occupied_pages.?[2] |= 0x1000;
    try std.testing.expectError(error.OccupiedS2StatusPages, runner.attachMenu(in));
    backing.occupied_pages = base_pages;
    backing.visit += 1;
    try std.testing.expectError(error.StaleS2StatusSheet, runner.attachMenu(in));
    backing.visit -= 1;
    try std.testing.expect(ns.presentation == null and ns.menu == null and ns.armed == runner.ordinal);
    try std.testing.expectEqual(initial_draw, runner.draws.cursor);
    try runner.attachMenu(in);
    try std.testing.expectError(error.StaleS2SecondCommands, runner.attachMenu(in));
    // Hold Confirm from *before* the menu opens: it cannot choose a row.
    const begin = runner.ordinal;
    try advanceToMenu(runner, .top, 4);
    try std.testing.expect(ns.menu.?.cursor == 0 and ns.menu.?.item_count == 3 and runner.ordinal == begin + 19);
    for (ns.menu.?.windows[0..3]) |w| try std.testing.expect(w.phase == .open and w.remaining == 0);
    try runner.advanceMenu(runner.ordinal + 1, 4);
    try std.testing.expect(ns.menu.?.phase == .top and ns.pending[0].?.command == 255);
    try runner.advanceMenu(runner.ordinal + 1, 0);
    // Probe the same top handler transactionally: unsupported controls
    // cannot select Fight or mutate the current host's held/edge history.
    const top_tick = ns.menu.?.ordinal;
    try std.testing.expectError(error.UnboundS2CompoundInput, ns.menu.?.tick(q, top_tick + 1, 0x4004, false));
    try std.testing.expect(ns.menu.?.phase == .top and ns.menu.?.ordinal == top_tick and ns.menu.?.held == 0);
    try runner.advanceMenu(runner.ordinal + 1, 0x4000);
    try std.testing.expectEqual(@as(u8, 1), ns.menu.?.cursor);
    try runner.advanceMenu(runner.ordinal + 1, 0x1000);
    try std.testing.expectEqual(@as(u8, 0), ns.menu.?.cursor);
    try runner.advanceMenu(runner.ordinal + 1, 4);
    const fight = runner.ordinal;
    try std.testing.expect(ns.pending[0].?.command == 255 and ns.pending[1].?.command == 255 and q.count == 0);
    for (0..2) |i| {
        try advanceToMenu(runner, .actor_command, 0);
        try std.testing.expect(ns.menu.?.actor == i and ns.menu.?.cursor == 0);
        const attack = (vb and i == 1) or (!vb and i == 0);
        if (!attack) {
            try runner.advanceMenu(runner.ordinal + 1, 0x4000);
            try std.testing.expectEqual(@as(u8, 1), ns.menu.?.cursor);
        }
        try runner.advanceMenu(runner.ordinal + 1, 4);
        if (attack) {
            try advanceToMenu(runner, .attack_target, 4);
            try std.testing.expect(ns.menu.?.target_count > 0 and ns.pending[i].?.command == 0 and ns.menu.?.commands[i] == null and ns.pending[i].?.target == 255);
            try runner.advanceMenu(runner.ordinal + 1, 0);
            try runner.advanceMenu(runner.ordinal + 1, 4);
        }
    }
    try advanceToMenu(runner, .group_confirm, 0);
    const ai: usize = if (vb) 1 else 0;
    const di = 1 - ai;
    try std.testing.expect(ns.menu.?.commands[ai].? == 0 and ns.menu.?.targets[ai].? == ns.pending[ai].?.target and ns.menu.?.commands[di].? == 1);
    const enemy_target = ns.pending[ai].?.target;
    try std.testing.expect(enemy_target >= q.n and enemy_target < q.n + q.m and q.enemies[enemy_target - q.n].position <= 3);
    try std.testing.expect(q.choices[0] == null and q.choices[1] == null and q.count == 0 and ns.menu.?.cursor == 0);
    try std.testing.expectEqual(initial_hp, [2]u16{ q.people[0].hp, q.people[1].hp });
    try runner.advanceMenu(runner.ordinal + 1, 4);
    const yes = runner.ordinal;
    try std.testing.expect(ns.status_released == null and ns.turn_prepared == null and q.count == 0);
    var before_numbers: usize = 0;
    var word_before: u32 = 0;
    var iterations: usize = 0;
    while (ns.numbers == null and iterations < 100) : (iterations += 1) {
        if (ns.phase == .issue_commands) {
            try std.testing.expect(q.choices[ai].? == .attack and q.choices[di].? == .defend and q.round == 2 and q.count == 0 and q.people[di].defender.actor.status == 0x08000000);
            try std.testing.expectEqualDeep(initial_uses, q.uses);
            try std.testing.expectEqual(initial_hp, [2]u16{ q.people[0].hp, q.people[1].hp });
            try std.testing.expectEqual([6]u8{ 0, 0, 0, 0, 0, 0 }, q.targets.times_targeted);
            for (q.enemies[0..q.m]) |e| try std.testing.expect(e.times_targeted == 0);
            before_numbers = runner.draws.cursor;
            word_before = runner.draws.bios_state.?;
        }
        try runner.advanceMenu(runner.ordinal + 1, 4); // a held Yes can never start a second transaction
    }
    const numbers = ns.numbers orelse return error.UnboundS2NumericalList;
    try std.testing.expect(ns.status_prepared.? == begin + 1 and ns.status_installed.? == begin + 2);
    try std.testing.expect(ns.status_close.? > yes and ns.status_released.? == ns.status_close.? + 16 and ns.menu_returned.? > ns.status_released.? and ns.turn_prepared.? == ns.menu_returned.? + 1 and numbers.frame == ns.turn_prepared.? + 1);
    try std.testing.expect(ns.status_phase == .released and backing.claim == null and backing.last_issue == 1 and ns.sheet_receipt.?.slot == 76);
    try std.testing.expectEqual([2]u8{ 1, 3 }, ns.sheet_receipt.?.palettes);
    try std.testing.expectEqualDeep(base_pages, backing.occupied_pages);
    try std.testing.expectEqualDeep(base_cluts, backing.occupied_cluts);
    try std.testing.expectEqual(@as(u16, 0x1234), surface.getWord(0, 0));
    try std.testing.expectEqual(std.mem.readInt(u16, ready_words.bytes[16382..16384], .little), surface.getWord(959, 383));
    try std.testing.expectError(error.UnpreparedS2StatusSheet, ns.sheet_session.releaseSecondStatus(ns.sheet_receipt.?, ns.resource.?, &ns.read.?, ns.lease));
    try std.testing.expect(numbers.len > 0 and numbers.len == q.count and q.list[0] == .contact and q.list[0].contact.origin.round == 2 and q.list[0].contact.origin.index == 0);
    const first = q.list[0].contact;
    try std.testing.expect(numbers.before == first.draws.from and first.draws.to <= numbers.after and numbers.before >= before_numbers and first.draws.from < first.draws.to);
    // Qualified observations for the actual previous list, real held/edge
    // sequence above, current equipment and uninterrupted BIOS stream.
    // Both enemies actually dropped a party member. Neither writes field
    // defeat/party HP or authorizes playback. VB17 still spends its third chooser.
    try std.testing.expectEqual(@as(u8, 2), numbers.len);
    try std.testing.expect(numbers.frame == runner.ordinal + 1 and first.issuer == if (vb) @as(u8, 4) else 2);
    try std.testing.expect(first.affected == if (vb) @as(u8, 0) else 1);
    try std.testing.expect(first.kind == .hit and first.before.hp == if (vb) @as(u16, 11) else 20);
    try std.testing.expect(first.after.hp == 0 and first.after.status == 0x00800000);
    try std.testing.expect(first.draws.from == if (vb) @as(usize, 70) else 23);
    try std.testing.expect(first.draws.to == if (vb) @as(usize, 79) else 31);
    try std.testing.expectEqual(@as(u32, if (vb) 0xe38b8b5c else 0xa1b3094f), runner.draws.bios_state.?);
    try std.testing.expectEqual(@as(usize, if (vb) 97 else 37), runner.draws.cursor);
    try std.testing.expect(numbers.hold == null and q.phase == .list_exhausted and (try q.disposition()) == .no_party_control);
    for (q.records(), 0..) |node, j| try std.testing.expect(node == .contact and node.contact.origin.round == 2 and node.contact.origin.index == j and node.contact.defeat == null); // party KOs, not enemy prizes
    var legal = word_before;
    for (before_numbers..runner.draws.cursor) |_| _ = feedbackOracleDraw(&legal);
    try std.testing.expectEqual(legal, runner.draws.bios_state.?);
    var all = initial_word;
    for (initial_draw..runner.draws.cursor) |_| _ = feedbackOracleDraw(&all);
    try std.testing.expectEqual(all, legal);
    try std.testing.expectError(error.StaleS2ActionFrame, q.incomingPrograms(old));
    try std.testing.expect(std.meta.eql(old_list, runner.traces));
    try std.testing.expectEqualDeep(initial_bag, bag.*);
    const final_cursor = runner.draws.*;
    const hp_after = [2]u16{ q.people[0].hp, q.people[1].hp };
    try std.testing.expectError(numbers.hold orelse error.UnboundS2SecondListPlayback, runner.advanceMenu(runner.ordinal + 1, 4));
    try std.testing.expectError(numbers.hold orelse error.UnboundS2SecondListPlayback, runner.advance(runner.ordinal + 1));
    try std.testing.expectEqualDeep(final_cursor, runner.draws.*);
    try std.testing.expectEqual(hp_after, [2]u16{ q.people[0].hp, q.people[1].hp });
    std.debug.print("SEC second commands {s}: sheet {d}/{d} released {d}; Fight {d} target {d}, Yes {d} prepared {d}; first #{d} {s} {d}->{d} HP {d}->{d}, draws {d}..{d}; {d} new nodes, list stream {d}:{x}, party {any}, first withheld decision {?}. No second playback/field.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", ns.status_prepared.?, ns.status_installed.?, ns.status_released.?, fight, enemy_target, yes, ns.turn_prepared.?, first.origin.index, @tagName(first.kind), first.issuer, first.affected, first.before.hp, first.after.hp, first.draws.from, first.draws.to, numbers.len, runner.draws.cursor, legal, hp_after, numbers.hold });
    if (!want_loss) return;
    const rep = if (pilot.record_pages) |*m| m else return error.UnboundS2RecordPages;
    const pages = try sheet.RecordReady.load(rep, io, battle_dir, a);
    try verifyLossList(runner, &pages, &surface, &backing, initial_bag, old_list, vb, loss_inputs);
}
fn verifyLossList(runner: *s2_research.resident_list, pages: *const forms.second_pilot.sheet.RecordReady, surface: anytype, backing: *forms.second_pilot.sheet.Backing, bag: forms.second_pilot.Bag, old_list: anytype, vb: bool, loss_inputs: ?*const loss_handoff.Inputs) !void {
    const q = runner.source;
    const ns = &runner.continuation.?;
    const num = ns.numbers.?;
    const records = [2]acts.Record{ q.list[0].contact, q.list[1].contact };
    const held = runner.draws.*;
    const cluts = backing.occupied_cluts;
    const original_clocks = runner.ordinal;
    const before_shots = runner.shots;
    const prev = runner.traces[0].?.origin;
    for (runner.view.rows[0..q.n]) |r| try std.testing.expect(!r.ko_ack and r.status & 0x00800000 == 0);
    try std.testing.expectEqual(@as(?u8, null), (try q.disposition()).queuedProgram());
    var foreign_manifest = pages.manifest.*;
    var wrong = pages.*;
    wrong.manifest = &foreign_manifest;
    try std.testing.expectError(error.StaleS2RecordPages, runner.continueSecondList(num.frame, &wrong));
    try std.testing.expectError(error.StaleS2ResidentFrame, runner.continueSecondList(num.frame + 1, pages));
    try std.testing.expect(runner.ordinal == original_clocks and runner.loss == null and runner.draws.cursor == held.cursor);
    try std.testing.expect(std.meta.eql(old_list, runner.traces));
    try runner.continueSecondList(num.frame, pages);
    const l = &runner.loss.?;
    try std.testing.expect(std.meta.eql(old_list, l.prior));
    try std.testing.expect(l.first_page == .installed and l.first_page.installed.slot == 76 and l.second_page == null and runner.stage == .second_page and runner.ordinal == num.frame and runner.shots == before_shots);
    try std.testing.expectEqual(std.mem.readInt(u16, pages.bytes[0..2], .little), surface.getWord(896, 256));
    try std.testing.expectError(error.StaleS2ResidentFrame, runner.continueSecondList(num.frame, pages));
    try std.testing.expectError(error.StaleS2RecordPages, pages.install(runner, 77, &ns.sheet_session, backing, ns.resource.?, &ns.read.?, ns.lease));
    try std.testing.expect(l.second_page == null and backing.occupied_pages.?[2] & 0x2000 == 0);

    try runner.advance(num.frame + 1);
    try std.testing.expect(l.second_page.?.installed.slot == 77 and l.second_page_at == num.frame + 1 and runner.stage == .scan and runner.next == 0);
    try std.testing.expectEqualDeep(cluts, backing.occupied_cluts);
    try std.testing.expectEqual(std.mem.readInt(u16, pages.bytes[8192..8194], .little), surface.getWord(928, 256));
    try std.testing.expectError(error.StaleS2RecordPages, pages.install(runner, 77, &ns.sheet_session, backing, ns.resource.?, &ns.read.?, ns.lease));
    try std.testing.expectError(error.StaleS2ActionFrame, q.incomingPrograms(prev));
    try std.testing.expectError(error.UnboundS2ListDisposal, runner.continueDefeat(runner.ordinal + 1));
    var ticks: usize = 0;
    while (runner.stage != .before_disposal and ticks < 1500) : (ticks += 1) {
        runner.advance(runner.ordinal + 1) catch |err| {
            std.debug.print("LOSS {s} error {} F{d}, current {?}, next {d}, draw {d}:{x}, receipts {any}\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", err, runner.ordinal + 1, runner.current, runner.next, runner.draws.cursor, runner.draws.bios_state.?, l.corpse_at });
            for (runner.contacts[0..runner.count]) |ct| if (ct.anchor != null) {
                std.debug.print(" ct {s}/{s} src {d}→{d} status {x}, cb{d}, phase {s}\n", .{ @tagName(ct.phase), @tagName(ct.boundary), ct.resource.record.issuer, ct.resource.record.target, runner.view.rows[ct.resource.record.target].status, ct.callback, @tagName(q.phase) });
            };
            return err;
        };
        try std.testing.expectEqual([2]u16{ 0, 0 }, [2]u16{ q.people[0].hp, q.people[1].hp });
        try std.testing.expect(std.meta.eql(records, [2]acts.Record{ q.list[0].contact, q.list[1].contact }));
    }
    try std.testing.expect(runner.stage == .before_disposal and q.count == 2 and runner.drained_at.? + 29 == runner.ordinal and l.freed == null);
    // Negative: an unacknowledged recipient cannot release/free the formal
    // loss list even if both actual HPs are zero and its countdown finished.
    runner.view.rows[0].ko_ack = false;
    const before_reject = runner.draws.*;
    try std.testing.expectError(error.UnboundS2KillAcknowledgment, runner.continueDefeat(runner.ordinal + 1));
    runner.view.rows[0].ko_ack = true;
    try std.testing.expect(runner.stage == .before_disposal and l.freed == null and l.pending == null and before_reject.cursor == runner.draws.cursor);
    var previous: u32 = num.frame;
    for (runner.traces[0..2], records) |opt, r| {
        const tr = opt.?;
        try std.testing.expect(std.meta.eql(r, tr.issued));
        try std.testing.expect(tr.popped > previous and tr.started.? > tr.popped and tr.pose.? > tr.started.? and tr.returned.? >= tr.pose.? and tr.released.? >= l.corpse_at[r.target].?);
        previous = tr.popped;
        const row = runner.view.rows[r.target];
        const a = runner.runtime.actors[r.target];
        try std.testing.expect(row.program_id == 99 and row.ko_ack and row.status == r.after.status and row.amount == r.amount and a.machine.?.halted and a.animation == 3 and a.highlights == 0 and l.corpse_at[r.target].? == tr.recipient_done.?);
    }
    try std.testing.expectEqualDeep(bag, ns.saved.bag.*);
    try std.testing.expectError(error.UnboundS2RoundDisposition, runner.continueRound(runner.ordinal + 1));
    if (loss_inputs) |inputs| return loss_handoff.verify(runner, bag, inputs, vb);
    const end = runner.ordinal + 1;
    try runner.continueDefeat(end);
    try std.testing.expect(runner.stage == .defeat_requested and l.freed == end and l.freed_nodes == 2 and q.count == 0 and q.phase == .disposed and ns.round == 2 and ns.freed_nodes == l.prior_count);
    try std.testing.expectError(error.StaleS2ResidentFrame, runner.advance(runner.ordinal + 1));
    try std.testing.expectError(error.UnboundS2ListDisposal, runner.continueDefeat(runner.ordinal + 1));
    var word = held.bios_state.?;
    for (held.cursor..runner.draws.cursor) |_| _ = feedbackOracleDraw(&word);
    try std.testing.expectEqual(word, runner.draws.bios_state.?);
    try std.testing.expect(runner.draws.cursor == if (vb) @as(usize, 160) else 95);
    try std.testing.expect(end == if (vb) @as(u32, 521) else 500);
    const pending = l.pending.?;
    try std.testing.expect(pending.sound_command == 10 and pending.fade_parameter == 0 and pending.field_transition_argument == 0 and pending.fade_duration == 70 and pending.next_callback == 0x800bc118 and q.count == 0);
    try std.testing.expectEqualDeep(bag, ns.saved.bag.*);
    std.debug.print("SEC loss-list {s}: generation {d}, consumed original nodes {d}/{d}, first page {d}, next {d}, first poses {d}/{d}, party corpse+106 {any}, disposed {d} stream {d}:{x}. Separate terminal requests; no award or field return.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", runner.generation, q.round, l.freed_nodes, l.admitted, l.second_page_at.?, runner.traces[0].?.pose.?, runner.traces[1].?.pose.?, l.corpse_at, end, runner.draws.cursor, runner.draws.bios_state.? });
}

fn advanceToMenu(runner: *s2_research.resident_list, comptime phase: s2_research.resident_list.MenuPhase, held: u16) !void {
    var i: usize = 0;
    while (i < 100) : (i += 1) {
        if (runner.continuation.?.menu) |m| if (m.phase == phase) return;
        try runner.advanceMenu(runner.ordinal + 1, held);
    }
    return error.UnboundS2MenuGate;
}
// Independent readback of the newly exported inputs against the two original
// physical area banks. A legal numeric seed cannot authenticate a track or
// transform, and equal-looking backdrops need not be the same source row.
fn verifyResidentMaterial(a: A, files: std.Io.Dir, vb: bool, q: *const acts.Actions) !void {
    const raw = try files.readFileAlloc(io, if (vb) "areas/VB17.BIN" else "areas/VC02.BIN", a, .limited(1024 * 1024));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    try std.testing.expectEqualStrings(if (vb) "806a0dafbb8c13bbdac71344e4c1b54d9f10b93ccee918e50760764ffbf2e511" else "dd6f151032d193ddec926b0ce9871c676b2513a0fba71823309b198971e058c2", &std.fmt.bytesToHex(digest, .lower));
    const ptr = struct {
        fn at(d: []const u8, off: usize) u32 {
            return std.mem.readInt(u32, d[off..][0..4], .little) - 0x8010dc50;
        }
    }.at;
    const bg = ptr(raw, q.b.encounter.source_offset);
    const cam = ptr(raw, ptr(raw, bg + 20) + 12);
    const g = q.b.area.ground(q.b.encounter.*).?;
    const shot = g.default_shot.?;
    try std.testing.expect(bg == g.source and ptr(raw, cam + 36) == shot.table and ptr(raw, shot.table) == shot.entry and ptr(raw, shot.entry + 4) == shot.transform and std.mem.readInt(u32, raw[shot.entry..][0..4], .little) == shot.flags);
    for (shot.channels, 0..) |n, i| try std.testing.expectEqual(n, std.mem.readInt(i16, raw[shot.transform + 2 * i ..][0..2], .little));
    for (q.enemies[0..q.m]) |foe| {
        const v = try q.b.encounter.at(foe.ref.ordinal);
        const e = q.b.area.enemies[v.slots[foe.ref.physical].?.profile];
        const b = e.programs.?.binding.?;
        const pair = e.programs.?.idle.?;
        try std.testing.expect(e.source_offset == foe.ref.profile and ptr(raw, e.source_offset + 0xb8) == b.table and ptr(raw, e.source_offset + 0xbc) == b.sprite);
        try std.testing.expect(pair.selector == raw[e.source_offset + 167] and pair.rate == raw[e.source_offset + 168] and pair.selector == 0x8a and pair.rate == 10);
        for ([_]forms.feedback.IdleProgram{ pair.normal, pair.alternate.? }) |p| {
            const pc = ptr(raw, b.table + 4 * @as(usize, p.id));
            const cmd = if (p.id == 0) @as([]const u16, &.{ 12, 0, 3, 30, 13, 0 }) else @as([]const u16, &.{ 12, 2, 13, 0 });
            try std.testing.expect(pc == p.source and p.count == if (p.id == 0) @as(?u16, 30) else null);
            for (cmd, 0..) |op, i| try std.testing.expectEqual(op, std.mem.readInt(u16, raw[pc + 2 * i ..][0..2], .little));
            const row = ptr(raw, b.sprite + 28) + 8 * @as(usize, p.clip.id);
            const frames = ptr(raw, row + 4);
            try std.testing.expect(row == p.row and raw[row] == p.clip.frames.len and raw[row + 2] == 0 and !p.clip.loops);
            try std.testing.expectEqualSlices(u8, raw[frames..][0 .. 4 * p.clip.frames.len], std.mem.sliceAsBytes(p.clip.frames));
        }
    }
}
