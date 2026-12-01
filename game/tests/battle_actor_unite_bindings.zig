const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const copyUniteBindings = support.copyUniteBindings;

test "group Unite bindings validate source damage member and preserve older defaults" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var bundle = parsed.value;
    const unites = try a.dupe(host.UniteBinding, bundle.unites);
    defer a.free(unites);
    bundle.unites = unites;
    try bundle.validate();
    try std.testing.expectEqual(@as(?u8, 1), unites[2].damage_member);
    try std.testing.expect(unites[2].members[0].reaction_group);
    try std.testing.expectEqual(@as(?u16, 1), unites[2].dispatch_after);
    unites[2].damage_member = 2;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[2].damage_member = 0;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[2] = parsed.value.unites[2];
    bundle.schema = "suikoden-unite-actors/4";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    var members: [3][2]host.MemberBinding = undefined;
    for ([_]usize{ 2, 19, 20 }, 0..) |record, index| {
        unites[record].damage_member = null;
        @memcpy(&members[index], unites[record].members);
        unites[record].members = &members[index];
        for (&members[index]) |*member| member.fan = null;
        members[index][0].reaction_group = false;
        members[index][0].reaction_on_hit = false;
    }
    var bumpy: [2]host.MemberBinding = undefined;
    @memcpy(&bumpy, unites[6].members);
    for (&bumpy) |*member| {
        member.start_after = 0;
        member.reaction_on_hit = false;
    }
    unites[6].members = &bumpy;
    unites[6].damage_member = null;
    unites[6].damage_signal = 2;
    unites[6].transition = null;
    var fatal: [2]host.MemberBinding = undefined;
    @memcpy(&fatal, unites[13].members);
    for (&fatal) |*member| {
        member.deferred_entry = false;
        member.reaction_on_hit = false;
        member.reaction_variant = 0;
    }
    unites[13].members = &fatal;
    unites[13].transition = null;
    unites[13].damage_member = null;
    unites[8].damage_member = null;
    var bandit: [2]host.MemberBinding = undefined;
    @memcpy(&bandit, unites[17].members);
    for (&bandit) |*member| {
        member.hit_camera = null;
        member.deferred_entry = false;
        member.reaction_on_hit = false;
        member.reaction_variant = 0;
    }
    unites[17].members = &bandit;
    unites[17].transition = null;
    unites[17].damage_member = null;
    for (unites) |*unite| {
        unite.controller = null;
        unite.damage_target_signal = null;
        unite.damage_reaction = true;
    }
    try bundle.validate();
    const encoded = try std.json.Stringify.valueAlloc(a, bundle, .{});
    defer a.free(encoded);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "reaction_group") == null);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "damage_member") == null);
}

test "unite actor bundle resolves all32 records and preserves explicit multi-program choices" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    const bundle = &parsed.value;
    try std.testing.expectEqual(@as(usize, 84), bundle.programs.programs.len);
    try std.testing.expectEqual(@as(usize, 53), bundle.animations.resources.len);
    for (0..32) |record| {
        const unite = bundle.find(@intCast(record)).?;
        try std.testing.expectEqual(record, unite.record);
        for (unite.members) |member| {
            const member_resource = bundle.library().resources.find(member.id).?;
            try std.testing.expectEqualStrings(member.id, member_resource.id);
            for (member.programs) |id| try std.testing.expectEqualStrings(id, bundle.library().programs.find(id).?.id);
        }
    }
    try std.testing.expect(bundle.find(32) == null);
    try std.testing.expectEqualStrings("common/fisherman_return", bundle.find(1).?.return_program.?);
    try std.testing.expectEqual(@as(usize, 2), bundle.find(6).?.members[0].programs.len);
    try std.testing.expectEqual(@as(usize, 3), bundle.find(29).?.members[0].programs.len);
}

test "unite actor bundle rejects broken record member resource program and animation bindings" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var bad = parsed.value;
    bad.schema = "suikoden-unite-actors/0";
    try std.testing.expectError(error.InvalidUniteBindings, bad.validate());
    bad = parsed.value;
    bad.unites = bad.unites[0..31];
    try std.testing.expectError(error.InvalidUniteBindings, bad.validate());
    bad = parsed.value;
    var scenes: [32]host.UniteBinding = undefined;
    @memcpy(&scenes, bad.unites);
    bad.unites = &scenes;
    scenes[1].record = 0;
    try std.testing.expectError(error.InvalidUniteBindings, bad.validate());
    scenes[1] = parsed.value.unites[1];
    var members: [2]host.MemberBinding = undefined;
    @memcpy(&members, scenes[0].members);
    scenes[0].members = &members;
    members[1] = members[0];
    try std.testing.expectError(error.InvalidUniteBindings, bad.validate());
    members[1] = parsed.value.unites[0].members[1];
    members[0].id = "missing_actor";
    try std.testing.expectError(error.MissingActorResource, bad.validate());
    members[0] = parsed.value.unites[0].members[0];
    members[0].programs = &.{"pahn/missing"};
    try std.testing.expectError(error.MissingUniteProgram, bad.validate());
    members[0].programs = &.{"gremio/unite_9"};
    try std.testing.expectError(error.InvalidUniteBindings, bad.validate());
    members[0] = parsed.value.unites[0].members[0];
    scenes[0].return_program = "missing_return";
    try std.testing.expectError(error.MissingUniteProgram, bad.validate());
    scenes[0] = parsed.value.unites[0];
    var resources: [53]host.Resource = undefined;
    @memcpy(&resources, bad.animations.resources);
    bad.animations.resources = &resources;
    for (&resources) |*resource_entry| if (std.mem.eql(u8, resource_entry.id, "pahn")) {
        resource_entry.clips = resource_entry.clips[0..1];
    };
    try std.testing.expectError(error.MissingActorAnimation, bad.validate());
}

test "Unite schedules validate phases and preserve legacy content identity" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    var members: [32][4]host.MemberBinding = undefined;
    bundle.schema = "suikoden-unite-actors/2";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    @memcpy(members[7][0..3], unites[7].members);
    unites[7].members = members[7][0..3];
    members[7][0].reaction_variant = 4;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[7][0].reaction_variant = 1;
    members[7][0].reaction_on_hit = false;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[7] = parsed.value.unites[7];
    unites[5].dispatch_after = 0;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[5] = parsed.value.unites[5];
    @memcpy(members[5][0..4], unites[5].members);
    unites[5].members = &members[5];
    members[5][3].start_after = 1000;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[5][3] = parsed.value.unites[5].members[3];
    unites[5].dispatch_after = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    for (&unites, 0..) |*unite, index| {
        unite.* = parsed.value.unites[index];
        @memcpy(members[index][0..unite.members.len], unite.members);
        for (members[index][0..unite.members.len]) |*member| {
            member.start_after = 0;
            member.deferred_entry = false;
            member.reaction_on_hit = false;
            member.reaction_variant = 0;
            member.reaction_group = false;
            member.fan = null;
            member.hit_camera = null;
            member.entry_program = null;
        }
        unite.members = members[index][0..unite.members.len];
        unite.dispatch_after = null;
        unite.assist_after_damage = false;
        unite.transition = null;
        unite.embedded_returns = false;
        unite.damage_member = null;
        unite.damage_signal = 2;
        unite.damage_target_signal = null;
        unite.damage_reaction = true;
        unite.controller = null;
    }
    bundle.schema = "suikoden-unite-actors/1";
    try bundle.validate();
    const legacy = unites[0];
    const expected = try std.json.Stringify.valueAlloc(a, .{ .record = legacy.record, .name = legacy.name, .members = legacy.members, .return_program = legacy.return_program }, .{});
    defer a.free(expected);
    const actual = try std.json.Stringify.valueAlloc(a, legacy, .{});
    defer a.free(actual);
    try std.testing.expectEqualStrings(expected, actual);
    const member_json = try std.json.Stringify.valueAlloc(a, legacy.members[0], .{});
    defer a.free(member_json);
    const old_member_json = try std.json.Stringify.valueAlloc(a, .{ .id = legacy.members[0].id, .programs = legacy.members[0].programs }, .{});
    defer a.free(old_member_json);
    try std.testing.expectEqualStrings(old_member_json, member_json);
}

test "Unite phase bindings validate entry choices signals and deferred prefixes" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    const original = unites[28];
    bundle.schema = "suikoden-unite-actors/3";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    unites[28].transition.?.signal = 3;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[28] = original;
    unites[28].transition.?.trigger_member = 3;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[28] = original;
    var dispatches = original.transition.?.dispatches[0..2].*;
    unites[28].transition.?.dispatches = &dispatches;
    dispatches[1] = dispatches[0];
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    dispatches[1] = original.transition.?.dispatches[1];
    dispatches[0].program = original.members[0].programs[0];
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[28] = original;
    unites[28].return_program = unites[0].return_program;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[28] = original;
    var members = original.members[0..3].*;
    unites[28].members = &members;
    unites[28].dispatch_after = 1;
    members[1].entry_program = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[1] = original.members[1];
    try bundle.validate();
    const programs = try a.dupe(vm.Program, bundle.programs.programs);
    defer a.free(programs);
    bundle.programs.programs = programs;
    for (programs) |*program| if (std.mem.eql(u8, program.id, "fuma/unite_11")) {
        const instructions = try a.dupe(vm.Instruction, program.instructions);
        defer a.free(instructions);
        program.instructions = instructions;
        instructions[0] = .{ .command = .{ .signal_set = .{ .target = .self, .bits = 2 } } };
        try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
        break;
    };
}

test "controller fan bindings require dedicated schema signal and single initial pose" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    var members: [2]host.MemberBinding = undefined;
    @memcpy(&members, unites[2].members);
    unites[2].members = &members;
    try bundle.validate();
    const fan = members[0].fan.?;
    members[0].fan.?.signal = 3;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[0].fan = fan;
    members[0].fan.?.node_angles = .{ 0, 0, 0 };
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[0].fan = fan;
    members[0].fan.?.animation = 65535;
    try std.testing.expectError(error.MissingActorAnimation, bundle.validate());
    members[0].fan = fan;
    bundle.schema = "suikoden-unite-actors/5";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
}

test "secondary Unite damage controls reject conflicting masks and preserve defaults" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    try std.testing.expectEqual(@as(u16, 16), unites[6].damage_signal);
    try std.testing.expectEqual(@as(?u16, 1), unites[6].dispatch_after);
    unites[6].damage_signal = 3;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[6].damage_signal = 2;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[6].damage_signal = 16;
    bundle.schema = "suikoden-unite-actors/6";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
}

test "deferred Unite entry requires schema and a reachable initialized trigger" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    var members: [2]host.MemberBinding = undefined;
    @memcpy(&members, unites[13].members);
    unites[13].members = &members;
    try bundle.validate();
    bundle.schema = "suikoden-unite-actors/7";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    members[0].start_after = 1;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[0].start_after = 0;
    members[1].deferred_entry = true;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[1].deferred_entry = false;
    unites[13].transition = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
}

test "scene controller bindings require schema9 ordered phases and exclusive event ownership" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    var bundle = copyUniteBindings(parsed.value, &unites);
    try bundle.validate();
    bundle.schema = "suikoden-unite-actors/8";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    const original = unites[9];
    unites[9].controller.?.trigger_member = 3;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[9] = original;
    unites[9].controller.?.recipient_at = original.controller.?.damage_at;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[9] = original;
    unites[9].controller.?.recipient_rolls = &.{};
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[9] = original;
    unites[9].controller.?.cleanup_at += 1;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[9] = original;
    unites[9].damage_member = 0;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    unites[9] = original;
    unites[9].dispatch_after = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    const bytes = try std.json.Stringify.valueAlloc(a, unites[0], .{});
    defer a.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "controller") == null);
}

test "Martial arts queue bundle validates source members and rejects ambiguous dispatch" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/martial_actor_library.json"));
    defer parsed.deinit();
    const bindings = try a.dupe(host.UniteBinding, parsed.value.unites);
    defer a.free(bindings);
    var bundle = parsed.value;
    bundle.unites = bindings;
    const original = bindings[29];
    const members = try a.dupe(host.MemberBinding, original.members);
    defer a.free(members);
    bindings[29].members = members;
    try bundle.validate();
    bundle.schema = "suikoden-unite-actors/26";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    bindings[29].target_queue.?.damage = bindings[29].target_queue.?.recipient_return;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[29].target_queue = original.target_queue;
    members[1].loop_program = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[1] = original.members[1];
    members[1].entry_program = members[1].loop_program;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    members[1] = original.members[1];
    bindings[29].damage_reaction = true;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[29].damage_reaction = false;
    bindings[29].target_queue = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[29] = original;
    try bundle.validate();
}

test "Beat bindings reject missing children and mismatched resource or callback fields" {
    const parsed = try host.loadBundle(a, @embedFile("fixtures/beat_actor_library.json"));
    defer parsed.deinit();
    var bundle = parsed.value;
    const bindings = try a.dupe(host.UniteBinding, bundle.unites);
    defer a.free(bindings);
    bundle.unites = bindings;
    const original = bindings[27];
    bundle.schema = "suikoden-unite-actors/27";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bundle.schema = parsed.value.schema;
    bindings[27].beat_child = null;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[27] = original;
    bindings[27].beat_child.?.resource = "pahn";
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[27] = original;
    bindings[27].beat_child.?.home = .spawn;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    bindings[27] = original;
    bindings[27].beat_child.?.program = "ronnie/absent";
    try std.testing.expectError(error.MissingUniteProgram, bundle.validate());
    bindings[27] = original;
    bindings[27].damage_member = 0;
    try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
}
