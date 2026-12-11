//! Native Phase 2B-1 Battle Combat Actor compiler:
//! Ports physical runes (`export_physical_runes.py`), counter/parry/melee
//! actors (`export_counter_actors.py`), and party ranged/melee attackers
//! (`export_party_ranged_actors.py`).
const std = @import("std");
const area_art = @import("area_art.zig");
const battle_ground = @import("battle_ground.zig");
const battle_sections = @import("battle_sections.zig");
const catalog = @import("catalog.zig");
const char_content = @import("character_content");
const characters = @import("characters.zig");
const disc = @import("disc.zig");
const ir = @import("battle_actor_ir.zig");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const ps1_reader = @import("ps1_reader.zig");
const ps1 = @import("ps1_release.zig");
const sort = @import("sort.zig");
const zon = @import("zon_fmt.zig");
const preparation = @import("preparation.zig");

pub const main_base: u32 = ir.main_base;
pub const area_base: u32 = 0x80080000;
pub const battle_bin_base: u32 = 0x800AA000;

pub const RocklandPatrol = struct {
    pub const path = "DATA/01_AREA.A/VA2.BIN";
    pub const base: u32 = 0x80010000;
    pub const ids = [_][]const u8{ "empire_soldier_1", "empire_soldier_2", "empire_soldier_3" };

    pub fn directoryOffset(room: []const u8) !usize {
        const rec = area_art.roomRecord(room, 0) orelse return error.MissingPatrolRoom;
        const sec = area_art.sectionOffset(room, rec.section) orelse return error.MissingPatrolSection;
        return battle_ground.scriptedDirectory(room, sec, 0, base);
    }

    pub fn records(room: []const u8) ![ids.len]usize {
        const dir_off = try directoryOffset(room);
        const table = try battle_ground.ptr(room, dir_off + 12, base);
        var offsets: [ids.len]usize = undefined;
        for (&offsets, 1..) |*offset, local_id| offset.* = try battle_ground.ptr(room, table + 4 * local_id, base);
        return offsets;
    }
};

pub const PhysicalTechniqueId = enum { boar, clone, falcon, hate, shrike, trick };

pub const PhysicalInitialCamera = struct {
    updates: u32,
    binding: enum { absolute, recipient },
    position_q12: [3]i32,
    angles_q12: [3]i32,
    translation_q12: ?[3]i32 = null,
    scale_q12: [3]i32,
    preserve_translation: bool = false,
};

pub const PhysicalAuxiliary = struct {
    owner_value: u32,
    program: []const u8,
    resource: []const u8,
    animation: u16,
    position_offset_q12: [3]i32,
    home: enum { recipient },
    attachment: enum { recipient_current_pose },
};

pub const PhysicalTechnique = struct {
    id: PhysicalTechniqueId,
    numerator: u32,
    denominator: u32,
    members: []const []const u8,
    owner_program: []const u8,
    recipient_program: []const u8,
    initial_camera: ?PhysicalInitialCamera = null,
    recipient_dispatch_signal: u32,
    damage_signal: u32,
    ready_signal: u32,
    recovery_boundaries: u32,
    auxiliary: ?PhysicalAuxiliary = null,
};

pub const CounterDefender = struct {
    id: []const u8,
    response_program: []const u8,
    strike_program: []const u8,
    hurt_program: []const u8,
};

pub const CounterEnemy = struct {
    id: []const u8,
    counterable: bool,
    attack_program: ?[]const u8 = null,
    return_program: ?[]const u8 = null,
};

pub const ParryAttacker = struct {
    id: []const u8,
    attack_program: []const u8,
    return_program: []const u8,
};

pub const ParryDefender = struct {
    id: []const u8,
    response_program: []const u8,
    strike_program: []const u8,
    hurt_program: []const u8,
};

pub const Parries = struct {
    attackers: []const ParryAttacker,
    defenders: []const ParryDefender,
};

pub const VineArt = struct {
    strip: u16,
    leaves: [2]u16,
    leaf_extents: [2][2]u16,
};

pub const EnemySpecial = struct {
    attack_program: []const u8,
    hurt_program: []const u8,
    return_program: ?[]const u8 = null,
    damage_numerator: u8 = 2,
    damage_denominator: u8 = 1,
    clear_contact_signal: bool = true,
    return_camera: ?CriticalCamera = null,
};

pub const EnemyProjectile = struct {
    owner_program: []const u8,
    child_program: []const u8,
    animation: u32,
    position_z_q12: i32,
    camera: CriticalCamera,
};

pub const MeleeEnemy = struct {
    id: []const u8,
    vine_art: ?VineArt = null,
    attack_program: []const u8,
    hurt_program: []const u8,
    return_program: []const u8,
    special: ?EnemySpecial = null,
    projectile: ?EnemyProjectile = null,
};

pub const PartyReaction = struct {
    id: []const u8,
    response_program: []const u8,
    return_program: ?[]const u8 = null,
};

pub const MeleeSection = struct {
    enemies: []const MeleeEnemy,
    party_reactions: []PartyReaction,
};

pub const CoverSection = struct {
    guard_program: []const u8,
    ward_program: []const u8,
    return_program: []const u8,
};

pub const CooperationSection = struct {
    id: []const u8,
    allies: [4][]const u8,
    fallback_program: []const u8,
    approach_program: []const u8,
    lift_program: []const u8,
    launch_program: []const u8,
};

pub const AttackerBinding = struct {
    id: []const u8,
    attack_program: []const u8,
    return_program: []const u8,
    hurt_program: []const u8,
    critical_hurt_program: []const u8,
};

pub const DodgeBinding = struct {
    id: []const u8,
    response_program: []const u8,
};

pub const CriticalCameraTarget = struct {
    focus: [3]i32,
    angles: [3]i32,
    translation: [3]i32,
    scale: [3]i32,

    pub fn read(data: []const u8, offset: usize, comptime fractional_bits: u5) !CriticalCameraTarget {
        if (offset > data.len or data.len - offset < 48) return error.CameraBlockOutOfBounds;
        var target: CriticalCameraTarget = undefined;
        inline for (.{ "focus", "angles", "translation", "scale" }, 0..) |field, index| {
            for (&@field(target, field), 0..) |*component, axis| {
                component.* = readI32(data, offset + 12 * index + 4 * axis) >> fractional_bits;
            }
        }
        return target;
    }
};

pub const CriticalCamera = struct {
    updates: u32,
    target: CriticalCameraTarget,
};

pub const AttackerFamily = struct {
    attackers: []const AttackerBinding,
    dodges: []const DodgeBinding,
    critical_camera: CriticalCamera,
};

pub const CounterSection = struct {
    defenders: []const CounterDefender,
    enemies: []const CounterEnemy,
    parries: Parries,
    melee: MeleeSection,
    cover: CoverSection,
    cooperation: CooperationSection,
    ranged: AttackerFamily,
    party_melee: AttackerFamily,
};

pub const Phase2b1Packet = struct {
    programs: ir.ProgramSet,
    animations: ir.AnimationSet,
    physical: []const PhysicalTechnique,
    counter: CounterSection,
};

const EnemySpec = struct {
    region: u8,
    native_id: u8,
    id: []const u8,
    is_later: bool,
};

pub const DiscFileCache = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    map: std.StringHashMap([]const u8),

    pub fn areaEnemy(self: *DiscFileCache, region: u8, native_id: u8) !struct { data: []const u8, record: usize } {
        const raw = try self.get(areaDataPath(region));
        const directory = try battle_ground.areaDirectory(raw, area_base);
        const record = try battle_ground.ptr(raw, directory.enemy_table + 4 * @as(usize, native_id), area_base);
        return .{ .data = raw, .record = record };
    }

    pub fn init(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) DiscFileCache {
        return .{
            .io = io,
            .allocator = allocator,
            .image = image,
            .entries = entries,
            .map = std.StringHashMap([]const u8).init(allocator),
        };
    }

    pub fn deinit(self: *DiscFileCache) void {
        var it = self.map.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            self.allocator.free(kv.value_ptr.*);
        }
        self.map.deinit();
    }

    pub fn get(self: *DiscFileCache, path: []const u8) ![]const u8 {
        const clean = if (path.len > 0 and path[0] == '/') path[1..] else path;
        if (self.map.get(clean)) |cached| return cached;
        const entry = try catalog.findEntry(self.entries, clean);
        var data = try self.image.extract(self.io, self.allocator, entry.lba, entry.size);
        errdefer self.allocator.free(data);
        if (std.mem.endsWith(u8, clean, "/VC6.BIN")) {
            const vc61_entry = try catalog.findEntry(self.entries, "DATA/06_AREA.C/VC61.BIN");
            const vc61 = try self.image.extract(self.io, self.allocator, vc61_entry.lba, vc61_entry.size);
            defer self.allocator.free(vc61);
            const combined = try self.allocator.alloc(u8, data.len + vc61.len);
            @memcpy(combined[0..data.len], data);
            @memcpy(combined[data.len..], vc61);
            self.allocator.free(data);
            data = combined;
        }
        const owned_key = try self.allocator.dupe(u8, clean);
        errdefer self.allocator.free(owned_key);
        try self.map.put(owned_key, data);
        return data;
    }
};

const readU16 = ps1_reader.u16Le;
const readU32 = ps1_reader.u32Le;
const readI32 = ps1_reader.i32Le;

pub fn areaDataPath(reg: u8) []const u8 {
    return switch (reg) {
        'a' => "DATA/01_AREA.A/A_DATA.BIN",
        'b' => "DATA/02_AREA.B/B_DATA.BIN",
        'c' => "DATA/06_AREA.C/C_DATA.BIN",
        'd' => "DATA/07_AREA.D/D_DATA.BIN",
        'e' => "DATA/08_AREA.E/E_DATA.BIN",
        'f' => "DATA/09_AREA.F/F_DATA.BIN",
        'g' => "DATA/10_AREA.G/G_DATA.BIN",
        'h' => "DATA/11_AREA.H/H_DATA.BIN",
        'z' => "DATA/15_AREA.Z/Z_DATA.BIN",
        else => unreachable,
    };
}

/// Ordered enemy list matching `export_physical_runes.recipient_resources(include_later=True)`:
/// A(1..5), B(1..4), C(1..4), D(2), E(3,4), F(1), G(2), H(1), Z(2,3).
pub const recipient_order = [_]EnemySpec{
    .{ .region = 'a', .native_id = 1, .id = "bonbon", .is_later = false },
    .{ .region = 'a', .native_id = 2, .id = "mosquito", .is_later = false },
    .{ .region = 'a', .native_id = 3, .id = "crow", .is_later = false },
    .{ .region = 'a', .native_id = 4, .id = "wild_boar", .is_later = false },
    .{ .region = 'a', .native_id = 5, .id = "red_soldier_ant", .is_later = false },

    .{ .region = 'b', .native_id = 1, .id = "killer_rabbit", .is_later = false },
    .{ .region = 'b', .native_id = 2, .id = "flying_squirrel", .is_later = true },
    .{ .region = 'b', .native_id = 3, .id = "beast_commander", .is_later = false },
    .{ .region = 'b', .native_id = 4, .id = "roc", .is_later = true },

    .{ .region = 'c', .native_id = 1, .id = "kobold_type_1", .is_later = false },
    .{ .region = 'c', .native_id = 2, .id = "kobold_type_2", .is_later = false },
    .{ .region = 'c', .native_id = 3, .id = "kobold_type_3", .is_later = false },
    .{ .region = 'c', .native_id = 4, .id = "strong_arm", .is_later = false },

    .{ .region = 'd', .native_id = 2, .id = "mad_ivy", .is_later = true },
    .{ .region = 'e', .native_id = 3, .id = "hell_hound", .is_later = true },
    .{ .region = 'e', .native_id = 4, .id = "grave_master", .is_later = true },
    .{ .region = 'f', .native_id = 1, .id = "ivy", .is_later = true },
    .{ .region = 'g', .native_id = 2, .id = "grizzly_bear", .is_later = true },
    .{ .region = 'h', .native_id = 1, .id = "rabbit_bird", .is_later = true },
    .{ .region = 'z', .native_id = 2, .id = "simurgh", .is_later = true },
    .{ .region = 'z', .native_id = 3, .id = "orc", .is_later = true },
};

const ResolvedEnemy = struct {
    spec: EnemySpec,
    raw: []const u8,
    base: u32 = area_base,
    record_off: usize,
    section_off: usize,
    anim_table_end_opt: ?usize,

    fn script(self: ResolvedEnemy, allocator: std.mem.Allocator, table: usize, slot: usize) ![]ir.RawOp {
        const start = try battle_ground.ptr(self.raw, table + 4 * slot, self.base);
        return ir.stream(allocator, self.raw, start, table, self.base);
    }
};

fn resolveRecipientEnemies(allocator: std.mem.Allocator, files: *DiscFileCache) ![]const ResolvedEnemy {
    var list = try allocator.alloc(ResolvedEnemy, recipient_order.len);
    for (recipient_order, 0..) |spec, i| {
        const source = try files.areaEnemy(spec.region, spec.native_id);
        const raw = source.data;
        const record_off = source.record;
        const section_off = try battle_ground.ptr(raw, record_off + 44, area_base);
        var ate: ?usize = null;
        if (std.mem.eql(u8, spec.id, "rabbit_bird")) {
            ate = try battle_ground.ptr(raw, section_off + 8, area_base);
        }
        list[i] = .{
            .spec = spec,
            .raw = raw,
            .record_off = record_off,
            .section_off = section_off,
            .anim_table_end_opt = ate,
        };
    }
    return list;
}

fn replaceColonWithUnderscore(alloc: std.mem.Allocator, s: []const u8) ![]const u8 {
    return std.mem.replaceOwned(u8, alloc, s, ":", "_");
}

pub fn appendUniqueUsize(alloc: std.mem.Allocator, list: *std.ArrayList(usize), val: i32) !void {
    if (val < 0) return;
    const u: usize = @intCast(val);
    if (std.mem.indexOfScalar(usize, list.items, u) == null) {
        try list.append(alloc, u);
    }
}

fn buildPhysicalRunes(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    enemies: []const ResolvedEnemy,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
    layout: ps1.MainLayout,
) ![]const PhysicalTechnique {
    const TechSpec = struct {
        id: PhysicalTechniqueId,
        rune: u8,
        mult_va: u32,
    };
    const tech_specs = [_]TechSpec{
        .{ .id = .boar, .rune = 8, .mult_va = 0x800F8B2C },
        .{ .id = .shrike, .rune = 9, .mult_va = 0x800F9024 },
        .{ .id = .falcon, .rune = 10, .mult_va = 0x800F8CB4 },
        .{ .id = .hate, .rune = 11, .mult_va = 0x800F8F70 },
        .{ .id = .trick, .rune = 12, .mult_va = 0x800F90D4 },
        .{ .id = .clone, .rune = 13, .mult_va = 0x800F8BEC },
    };

    var by_rune = std.AutoHashMap(u8, char_content.SourceTemplate).init(arena);
    for (roster) |r| {
        if (r.rune_id >= 8 and r.rune_id <= 12) {
            try by_rune.put(r.rune_id, r);
        }
    }

    var local_progs = std.StringHashMap(ir.Program).init(arena);
    var req_map = std.StringHashMap(struct { tpl: char_content.SourceTemplate, anims: std.ArrayList(usize) }).init(arena);

    const addPhysProg = struct {
        fn run(
            alloc: std.mem.Allocator,
            progs: *std.StringHashMap(ir.Program),
            global_lib: *ir.ActorLibrary,
            identifier: []const u8,
            src_raw: []const u8,
            off: usize,
            table_off_opt: ?usize,
            prefix: []const u8,
            base: u32,
        ) ![]ir.RawOp {
            const ops = try ir.stream(alloc, src_raw, off, table_off_opt, base);
            const comp = try ir.compileOperations(alloc, ops, prefix, &.{}, null);
            if (comp.has_unsupported or comp.instructions == null) return error.UnloweredPhysicalProgram;
            const prog: ir.Program = .{ .id = identifier, .instructions = comp.instructions.? };
            try progs.put(identifier, prog);
            try global_lib.addProgram(prog);
            return ops;
        }
    }.run;

    var techniques = try arena.alloc(PhysicalTechnique, tech_specs.len);

    for (tech_specs, 0..) |ts, ti| {
        const num_word = try catalog.vword(main_body, main_base, layout.battleCode(ts.mult_va));
        const prefix = try std.fmt.allocPrint(arena, "physical/{s}", .{@tagName(ts.id)});

        var src_raw: []const u8 = undefined;
        var base: u32 = 0;
        var table_off_opt: ?usize = null;
        var offsets: [2]usize = undefined;
        var members: []const char_content.SourceTemplate = undefined;

        if (ts.id == .clone) {
            src_raw = main_body;
            base = main_base;
            table_off_opt = null;
            offsets = .{ layout.data(0x8016C83C) - main_base, layout.data(0x8016C908) - main_base };
            members = roster;
        } else {
            const member = by_rune.get(ts.rune).?;
            const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{member.sprite_file.?});
            src_raw = try files.get(ppath);
            base = 0;
            const tab = readU32(src_raw, 32);
            table_off_opt = tab;
            offsets = .{ readU32(src_raw, tab + 13 * 4), readU32(src_raw, tab + 14 * 4) };
            const one = try arena.alloc(char_content.SourceTemplate, 1);
            one[0] = member;
            members = one;
        }

        const owner_id = try std.fmt.allocPrint(arena, "{s}/owner", .{prefix});
        const recip_id = try std.fmt.allocPrint(arena, "{s}/recipient", .{prefix});
        const owner_ops = try addPhysProg(arena, &local_progs, lib, owner_id, src_raw, offsets[0], table_off_opt, prefix, base);
        const recip_ops = try addPhysProg(arena, &local_progs, lib, recip_id, src_raw, offsets[1], table_off_opt, prefix, base);

        const roots = [_]ir.RootScript{ .{ .operations = owner_ops }, .{ .operations = recip_ops } };
        const children = try ir.auxiliaryScriptsForLayout(arena, src_raw, main_body, &roots, if (table_off_opt) |t| @as(u32, @intCast(t)) else null, base, layout);
        for (children) |ch| {
            const clean_key = try replaceColonWithUnderscore(arena, ch.id);
            const child_id = try std.fmt.allocPrint(arena, "{s}/auxiliary/{s}", .{ prefix, clean_key });
            const comp = try ir.compileOperations(arena, ch.operations, if (std.mem.eql(u8, ch.resource, "member")) prefix else null, &.{}, null);
            if (comp.has_unsupported or comp.instructions == null) return error.UnloweredPhysicalChild;
            const cprog: ir.Program = .{ .id = child_id, .instructions = comp.instructions.? };
            try local_progs.put(child_id, cprog);
            try lib.addProgram(cprog);
        }

        if (ts.id == .hate) {
            const tab = table_off_opt.?;
            const hate_off = readU32(src_raw, tab + 15 * 4);
            const hate_id = try std.fmt.allocPrint(arena, "{s}/auxiliary/hate", .{prefix});
            _ = try addPhysProg(arena, &local_progs, lib, hate_id, src_raw, hate_off, table_off_opt, prefix, 0);
        }

        var selected: std.ArrayList(usize) = .empty;
        try selected.append(arena, 0);
        const prefix_slash = try std.fmt.allocPrint(arena, "{s}/", .{prefix});
        var pit = local_progs.valueIterator();
        while (pit.next()) |prog| {
            if (!std.mem.startsWith(u8, prog.id, prefix_slash)) continue;
            for (prog.instructions) |ins| {
                if (ins != .command) continue;
                switch (ins.command) {
                    .animation => |a| try appendUniqueUsize(arena, &selected, a),
                    .child => |c| if (std.mem.eql(u8, c.resource, prefix)) try appendUniqueUsize(arena, &selected, c.animation),
                    else => {},
                }
            }
        }
        if (ts.id == .hate) try appendUniqueUsize(arena, &selected, 18);

        var member_ids = try arena.alloc([]const u8, members.len);
        for (members, 0..) |m, mi| {
            const stable = try @import("characters.zig").stableKey(arena, m.id, m.name.?);
            member_ids[mi] = stable;
            const gop = try req_map.getOrPut(stable);
            if (!gop.found_existing) {
                gop.value_ptr.* = .{ .tpl = m, .anims = .empty };
                try gop.value_ptr.anims.append(arena, 0);
            }
            for (selected.items) |aid| {
                try appendUniqueUsize(arena, &gop.value_ptr.anims, @intCast(aid));
            }
        }

        // Resolve member-relative `child.resource == prefix` -> member_ids[0]
        if (ts.id != .clone) {
            var p2it = local_progs.valueIterator();
            while (p2it.next()) |prog| {
                if (!std.mem.startsWith(u8, prog.id, prefix_slash)) continue;
                const mut_ins = try arena.dupe(ir.Instruction, prog.instructions);
                for (mut_ins) |*ins| {
                    if (ins.* == .command and ins.command == .child and std.mem.eql(u8, ins.command.child.resource, prefix)) {
                        var ch = ins.command.child;
                        ch.resource = member_ids[0];
                        ins.command = .{ .child = ch };
                    }
                }
                const updated: ir.Program = .{ .id = prog.id, .instructions = mut_ins };
                try lib.programs.put(prog.id, updated);
            }
        }

        const init_cam: ?PhysicalInitialCamera = if (ts.id == .shrike or ts.id == .trick)
            null
        else if (ts.id == .hate) blk: {
            const target = try CriticalCameraTarget.read(main_body, layout.data(0x8016C9DC) - main_base, 0);
            const upd_w = try catalog.vword(main_body, main_base, layout.battleCode(0x800F8D44));
            break :blk .{
                .updates = upd_w & 65535,
                .binding = .absolute,
                .position_q12 = target.focus,
                .angles_q12 = target.angles,
                .translation_q12 = target.translation,
                .scale_q12 = target.scale,
            };
        } else blk: {
            const upd_w = try catalog.vword(main_body, main_base, layout.battleCode(0x800F896C));
            break :blk .{
                .updates = upd_w & 65535,
                .binding = .recipient,
                .position_q12 = .{ 0, 0, -81920 },
                .angles_q12 = .{ -3145728, 0, 2490368 },
                .scale_q12 = .{ 21299200, 21299200, 21299200 },
                .preserve_translation = true,
            };
        };

        techniques[ti] = .{
            .id = ts.id,
            .numerator = num_word & 65535,
            .denominator = 10,
            .members = member_ids,
            .owner_program = owner_id,
            .recipient_program = recip_id,
            .initial_camera = init_cam,
            .recipient_dispatch_signal = 2,
            .damage_signal = 2,
            .ready_signal = 4,
            .recovery_boundaries = if (ts.id == .boar or ts.id == .clone) 2 else 0,
            .auxiliary = if (ts.id == .hate) .{
                .owner_value = 1,
                .program = "physical/hate/auxiliary/hate",
                .resource = member_ids[0],
                .animation = 18,
                .position_offset_q12 = .{ -40960, 0, -81920 },
                .home = .recipient,
                .attachment = .recipient_current_pose,
            } else null,
        };
    }

    // Party character resources used by physical runes
    var rit = req_map.iterator();
    while (rit.next()) |kv| {
        const stable = kv.key_ptr.*;
        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{kv.value_ptr.tpl.sprite_file.?});
        const raw = try files.get(ppath);
        const res = try ir.animationResource(arena, stable, raw, kv.value_ptr.anims.items, null, 0, null, null);
        try lib.mergeResource(res);
    }

    // Recipient enemy resources `{0, 1}`
    for (enemies) |e| {
        const res = try ir.animationResource(arena, e.spec.id, e.raw, &.{ 0, 1 }, e.section_off, area_base, null, e.anim_table_end_opt);
        try lib.mergeResource(res);
    }

    // common/decoy_response
    {
        const ops = try ir.stream(arena, main_body, layout.data(0x8016C448) - main_base, null, main_base);
        const comp = try ir.compileOperations(arena, ops, "physical/trick", &.{}, null);
        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredDecoyResponse;
        try lib.addProgram(.{ .id = "common/decoy_response", .instructions = comp.instructions.? });
    }

    // shared_impacts (82 pose count) from physical programs
    var shared_anims: std.ArrayList(usize) = .empty;
    var p_it = lib.programs.valueIterator();
    while (p_it.next()) |p| {
        if (!std.mem.startsWith(u8, p.id, "physical/") and !std.mem.eql(u8, p.id, "common/decoy_response")) continue;
        for (p.instructions) |ins| {
            if (ins == .command and ins.command == .child and std.mem.eql(u8, ins.command.child.resource, "shared_impacts")) {
                try appendUniqueUsize(arena, &shared_anims, ins.command.child.animation);
            }
        }
    }
    const sec0 = try catalog.toOffset(battle_bin_base, try catalog.readU32(battle_bin, 0), battle_bin.len);
    const shared_res = try ir.animationResource(arena, "shared_impacts", battle_bin, shared_anims.items, sec0, battle_bin_base, null, null);
    try lib.mergeResource(shared_res);

    return techniques;
}

fn addAuxChildren(
    arena: std.mem.Allocator,
    main_body: []const u8,
    raw: []const u8,
    roots: []const ir.RootScript,
    prefix: []const u8,
    table_va_opt: ?u32,
    base: u32,
    local_effects: []const ir.LocalEffect,
    member_res_opt: ?[]const u8,
    lib: *ir.ActorLibrary,
    out_progs: *std.ArrayList(ir.Program),
    layout: ps1.MainLayout,
) !void {
    const deps = try ir.auxiliaryScriptsForLayout(arena, raw, main_body, roots, table_va_opt, base, layout);
    for (deps) |ch| {
        const clean_key = try replaceColonWithUnderscore(arena, ch.id);
        const ident = try std.fmt.allocPrint(arena, "{s}/auxiliary/{s}", .{ prefix, clean_key });
        const comp = try ir.compileOperations(
            arena,
            ch.operations,
            if (std.mem.eql(u8, ch.resource, "member")) prefix else null,
            local_effects,
            member_res_opt,
        );
        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredCounterChild;
        const prog: ir.Program = .{ .id = ident, .instructions = comp.instructions.? };
        try lib.addProgram(prog);
        try out_progs.append(arena, prog);
    }
}

fn buildCounterActors(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    enemies: []const ResolvedEnemy,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
    layout: ps1.MainLayout,
) !struct {
    defenders: []const CounterDefender,
    enemies: []const CounterEnemy,
    parries: Parries,
    melee: MeleeSection,
    cover: CoverSection,
    cooperation: CooperationSection,
} {
    // 1. cover/{guard,ward,return}
    const cover_specs = [_]struct { key: []const u8, addr: u32 }{
        .{ .key = "cover/guard", .addr = 0x8016C270 },
        .{ .key = "cover/ward", .addr = 0x8016C29C },
        .{ .key = "cover/return", .addr = 0x8016C2B4 },
    };
    for (cover_specs) |cs| {
        const ops = try ir.stream(arena, main_body, layout.data(cs.addr) - main_base, null, main_base);
        const comp = try ir.compileOperations(arena, ops, "cover", &.{}, null);
        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredCoverProgram;
        try lib.addProgram(.{ .id = cs.key, .instructions = comp.instructions.? });
    }
    const cover: CoverSection = .{
        .guard_program = "cover/guard",
        .ward_program = "cover/ward",
        .return_program = "cover/return",
    };

    // 2. Party defenders (weapon_range & 1), parry attackers, and melee.party_reactions (all 78)
    var defenders: std.ArrayList(CounterDefender) = .empty;
    var parry_attackers: std.ArrayList(ParryAttacker) = .empty;
    var party_reactions: std.ArrayList(PartyReaction) = .empty;

    for (roster) |rec| {
        const weapon_va = try catalog.vword(main_body, main_base, layout.data(0x80165890) + 4 * @as(u32, rec.weapon_id));
        const weapon_off = try catalog.toOffset(main_base, weapon_va, main_body.len);
        const w_range = main_body[weapon_off + (if (layout.id.isJapanese()) @as(usize, 0x4A) else 0x56)];
        const id = try @import("characters.zig").stableKey(arena, rec.id, rec.name.?);
        const prefix = try std.fmt.allocPrint(arena, "counter/{s}", .{id});
        const parry_prefix = try std.fmt.allocPrint(arena, "parry/{s}", .{id});

        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{rec.sprite_file.?});
        const raw = try files.get(ppath);
        const tab = readU32(raw, 32);

        var local_progs: std.ArrayList(ir.Program) = .empty;
        var def_roots: std.ArrayList(ir.RootScript) = .empty;

        const resp_key = try std.fmt.allocPrint(arena, "{s}/response", .{prefix});
        const resp_ops = try ir.stream(arena, raw, readU32(raw, tab + 3 * 4), tab, 0);
        const resp_comp = try ir.compileOperations(arena, resp_ops, prefix, &.{}, id);
        if (resp_comp.has_unsupported or resp_comp.instructions == null) return error.UnloweredCounterProgram;
        const resp_prog: ir.Program = .{ .id = resp_key, .instructions = resp_comp.instructions.? };
        try lib.addProgram(resp_prog);
        try local_progs.append(arena, resp_prog);
        try def_roots.append(arena, .{ .operations = resp_ops });

        try party_reactions.append(arena, .{ .id = id, .response_program = resp_key });

        if ((w_range & 1) != 0) {
            const str_key = try std.fmt.allocPrint(arena, "{s}/strike", .{prefix});
            const str_ops = try ir.stream(arena, raw, readU32(raw, tab + 5 * 4), tab, 0);
            const str_comp = try ir.compileOperations(arena, str_ops, prefix, &.{}, id);
            if (str_comp.has_unsupported or str_comp.instructions == null) return error.UnloweredCounterProgram;
            const str_prog: ir.Program = .{ .id = str_key, .instructions = str_comp.instructions.? };
            try lib.addProgram(str_prog);
            try local_progs.append(arena, str_prog);
            try def_roots.append(arena, .{ .operations = str_ops });

            const hrt_key = try std.fmt.allocPrint(arena, "{s}/hurt", .{prefix});
            const hrt_ops = try ir.stream(arena, raw, readU32(raw, tab + 2 * 4), tab, 0);
            const hrt_comp = try ir.compileOperations(arena, hrt_ops, prefix, &.{}, id);
            if (hrt_comp.has_unsupported or hrt_comp.instructions == null) return error.UnloweredCounterProgram;
            const hrt_prog: ir.Program = .{ .id = hrt_key, .instructions = hrt_comp.instructions.? };
            try lib.addProgram(hrt_prog);
            try local_progs.append(arena, hrt_prog);
            try def_roots.append(arena, .{ .operations = hrt_ops });

            try defenders.append(arena, .{
                .id = id,
                .response_program = resp_key,
                .strike_program = str_key,
                .hurt_program = hrt_key,
            });
        }
        try addAuxChildren(arena, main_body, raw, def_roots.items, prefix, null, 0, &.{}, id, lib, &local_progs, layout);

        if ((w_range & 1) != 0) {
            var atk_roots: [2]ir.RootScript = undefined;
            const p_atk_key = try std.fmt.allocPrint(arena, "{s}/attack", .{parry_prefix});
            const p_atk_ops = try ir.stream(arena, raw, readU32(raw, tab + 1 * 4), tab, 0);
            const p_atk_comp = try ir.compileOperations(arena, p_atk_ops, parry_prefix, &.{}, id);
            if (p_atk_comp.has_unsupported or p_atk_comp.instructions == null) return error.UnloweredParryProgram;
            const p_atk_prog: ir.Program = .{ .id = p_atk_key, .instructions = p_atk_comp.instructions.? };
            try lib.addProgram(p_atk_prog);
            try local_progs.append(arena, p_atk_prog);
            atk_roots[0] = .{ .operations = p_atk_ops };

            const p_ret_key = try std.fmt.allocPrint(arena, "{s}/return", .{parry_prefix});
            const p_ret_ops = try ir.stream(arena, raw, readU32(raw, tab + 4 * 4), tab, 0);
            const p_ret_comp = try ir.compileOperations(arena, p_ret_ops, parry_prefix, &.{}, id);
            if (p_ret_comp.has_unsupported or p_ret_comp.instructions == null) return error.UnloweredParryProgram;
            const p_ret_prog: ir.Program = .{ .id = p_ret_key, .instructions = p_ret_comp.instructions.? };
            try lib.addProgram(p_ret_prog);
            try local_progs.append(arena, p_ret_prog);
            atk_roots[1] = .{ .operations = p_ret_ops };

            try addAuxChildren(arena, main_body, raw, &atk_roots, parry_prefix, null, 0, &.{}, id, lib, &local_progs, layout);
            try parry_attackers.append(arena, .{
                .id = id,
                .attack_program = p_atk_key,
                .return_program = p_ret_key,
            });
        }

        var selected: std.ArrayList(usize) = .empty;
        for ([5]usize{ 0, 1, 2, 5, 6 }) |b| try selected.append(arena, b);
        for (local_progs.items) |prog| {
            for (prog.instructions) |ins| {
                if (ins == .command and ins.command == .animation) {
                    try appendUniqueUsize(arena, &selected, ins.command.animation);
                }
            }
        }
        const res = try ir.animationResource(arena, id, raw, selected.items, null, 0, null, null);
        try lib.mergeResource(res);
    }

    // The room soldiers use the same reaction script table as the area enemies.
    var reaction_enemies: std.ArrayList(ResolvedEnemy) = .empty;
    try reaction_enemies.appendSlice(arena, enemies);
    const room = try files.get(RocklandPatrol.path);
    for (RocklandPatrol.ids, try RocklandPatrol.records(room), 1..) |id, record, local_id| {
        if (readU16(room, record + 0x26) & 3 == 0) continue;
        try reaction_enemies.append(arena, .{
            .spec = .{ .id = id, .region = 'a', .native_id = @intCast(local_id), .is_later = false },
            .raw = room,
            .base = RocklandPatrol.base,
            .record_off = record,
            .section_off = try battle_ground.ptr(room, record + 44, RocklandPatrol.base),
            .anim_table_end_opt = null,
        });
    }

    var counter_enemies: std.ArrayList(CounterEnemy) = .empty;
    var parry_defenders: std.ArrayList(ParryDefender) = .empty;
    var melee_enemies: std.ArrayList(MeleeEnemy) = .empty;
    var cooperation_opt: ?CooperationSection = null;

    const strong_arm_eff = [_]ir.LocalEffect{
        .{ .mode = 1, .slot = 6, .id = "ally_throw" },
        .{ .mode = 1, .slot = 9, .id = "fixed_projectile" },
    };
    const ivy_eff = [_]ir.LocalEffect{.{ .mode = 1, .slot = 9, .id = "ivy_vine" }};
    const crow_eff = [_]ir.LocalEffect{.{ .mode = 1, .slot = 5, .id = "crow_dive" }};
    const boar_eff = [_]ir.LocalEffect{.{ .mode = 2, .slot = 5, .id = "recipient_spin" }};

    for (reaction_enemies.items) |e| {
        const eid = e.spec.id;
        const feat = readU16(e.raw, e.record_off + 0x26);
        const counterable = (feat & 1) != 0;
        const can_parry = (feat & 2) != 0;
        const cb = readU32(e.raw, e.record_off + 48);

        const in_area_code = e.base == area_base and cb >= area_base and cb < area_base + e.raw.len;
        var ordinary_melee = (e.spec.region == 'c' and in_area_code) or
            (e.spec.region == 'a' and in_area_code and
                (std.mem.eql(u8, eid, "bonbon") or
                    std.mem.eql(u8, eid, "mosquito") or
                    std.mem.eql(u8, eid, "wild_boar") or
                    std.mem.eql(u8, eid, "crow") or
                    std.mem.eql(u8, eid, "red_soldier_ant")));
        if (e.spec.is_later) ordinary_melee = true;

        const local_eff: []const ir.LocalEffect = if (std.mem.eql(u8, eid, "strong_arm"))
            &strong_arm_eff
        else if (std.mem.eql(u8, eid, "ivy") or std.mem.eql(u8, eid, "mad_ivy"))
            &ivy_eff
        else if (std.mem.eql(u8, eid, "crow"))
            &crow_eff
        else if (std.mem.eql(u8, eid, "wild_boar"))
            &boar_eff
        else
            &.{};

        const tab_va = readU32(e.raw, e.record_off + 40);
        const tab_off = try catalog.toOffset(e.base, tab_va, e.raw.len);
        const melee_prefix = try std.fmt.allocPrint(arena, "melee/{s}", .{eid});

        if (ordinary_melee) {
            for ([3]usize{ 1, 2, 4 }) |slot| {
                const ops = try e.script(arena, tab_off, slot);
                const comp = try ir.compileOperations(arena, ops, melee_prefix, local_eff, null);
                if (comp.has_unsupported) {
                    ordinary_melee = false;
                    break;
                }
                for (comp.effects) |eff| {
                    if (!std.mem.eql(u8, eff, "blue_afterimages") and
                        !std.mem.eql(u8, eff, "ally_throw") and
                        !std.mem.eql(u8, eff, "recipient_spin") and
                        !std.mem.eql(u8, eff, "crow_dive") and
                        !std.mem.eql(u8, eff, "ivy_vine"))
                    {
                        ordinary_melee = false;
                        break;
                    }
                }
                if (!ordinary_melee) break;
            }
        }

        var binding: CounterEnemy = .{ .id = eid, .counterable = counterable };
        if (counterable or can_parry or ordinary_melee or std.mem.eql(u8, eid, "kobold_type_2")) {
            var all_roots: std.ArrayList(ir.RootScript) = .empty;
            var enemy_progs: std.ArrayList(ir.Program) = .empty;

            if (counterable) {
                const c_prefix = try std.fmt.allocPrint(arena, "counter/{s}", .{eid});
                const c_atk_key = try std.fmt.allocPrint(arena, "{s}/attack", .{c_prefix});
                const c_ret_key = try std.fmt.allocPrint(arena, "{s}/return", .{c_prefix});
                for ([2]struct { slot: usize, key: []const u8 }{
                    .{ .slot = 1, .key = c_atk_key },
                    .{ .slot = 4, .key = c_ret_key },
                }) |item| {
                    const ops = try e.script(arena, tab_off, item.slot);
                    const comp = try ir.compileOperations(arena, ops, c_prefix, &.{}, eid);
                    if (comp.has_unsupported or comp.instructions == null) return error.UnloweredCounterEnemy;
                    const prog: ir.Program = .{ .id = item.key, .instructions = comp.instructions.? };
                    try lib.addProgram(prog);
                    try enemy_progs.append(arena, prog);
                    try all_roots.append(arena, .{ .operations = ops });
                }
                binding.attack_program = c_atk_key;
                binding.return_program = c_ret_key;
            }

            if (can_parry) {
                const p_prefix = try std.fmt.allocPrint(arena, "parry/{s}", .{eid});
                var p_roots: std.ArrayList(ir.RootScript) = .empty;
                const p_resp = try std.fmt.allocPrint(arena, "{s}/response", .{p_prefix});
                const p_str = try std.fmt.allocPrint(arena, "{s}/strike", .{p_prefix});
                const p_hrt = try std.fmt.allocPrint(arena, "{s}/hurt", .{p_prefix});
                for ([3]struct { slot: usize, key: []const u8 }{
                    .{ .slot = 3, .key = p_resp },
                    .{ .slot = 5, .key = p_str },
                    .{ .slot = 2, .key = p_hrt },
                }) |item| {
                    const ops = try e.script(arena, tab_off, item.slot);
                    const comp = try ir.compileOperations(arena, ops, p_prefix, &.{}, eid);
                    if (comp.has_unsupported or comp.instructions == null) return error.UnloweredParryEnemy;
                    const prog: ir.Program = .{ .id = item.key, .instructions = comp.instructions.? };
                    try lib.addProgram(prog);
                    try enemy_progs.append(arena, prog);
                    try p_roots.append(arena, .{ .operations = ops });
                    try all_roots.append(arena, .{ .operations = ops });
                }
                try addAuxChildren(arena, main_body, e.raw, p_roots.items, p_prefix, tab_va, e.base, &.{}, eid, lib, &enemy_progs, layout);
                try parry_defenders.append(arena, .{
                    .id = eid,
                    .response_program = p_resp,
                    .strike_program = p_str,
                    .hurt_program = p_hrt,
                });
            }

            if (ordinary_melee) {
                var vine_art_opt: ?VineArt = null;
                if (std.mem.eql(u8, eid, "ivy") or std.mem.eql(u8, eid, "mad_ivy")) {
                    const et_off = try battle_ground.ptr(e.raw, e.section_off + 16, area_base);
                    const d6 = try battle_ground.ptr(e.raw, et_off + 4 * 6, area_base);
                    const d8 = try battle_ground.ptr(e.raw, et_off + 4 * 8, area_base);
                    vine_art_opt = .{
                        .strip = 7,
                        .leaves = .{ 6, 8 },
                        .leaf_extents = .{
                            .{ e.raw[d6 + 12], e.raw[d6 + 13] },
                            .{ e.raw[d8 + 12], e.raw[d8 + 13] },
                        },
                    };
                }

                var m_roots: std.ArrayList(ir.RootScript) = .empty;
                const m_atk = try std.fmt.allocPrint(arena, "{s}/attack", .{melee_prefix});
                const m_hrt = try std.fmt.allocPrint(arena, "{s}/hurt", .{melee_prefix});
                const m_ret = try std.fmt.allocPrint(arena, "{s}/return", .{melee_prefix});
                for ([3]struct { slot: usize, key: []const u8 }{
                    .{ .slot = 1, .key = m_atk },
                    .{ .slot = 2, .key = m_hrt },
                    .{ .slot = 4, .key = m_ret },
                }) |item| {
                    const ops = try e.script(arena, tab_off, item.slot);
                    const comp = try ir.compileOperations(arena, ops, melee_prefix, local_eff, eid);
                    if (comp.has_unsupported or comp.instructions == null) return error.UnloweredMeleeEnemy;
                    const prog: ir.Program = .{ .id = item.key, .instructions = comp.instructions.? };
                    try lib.addProgram(prog);
                    try enemy_progs.append(arena, prog);
                    try m_roots.append(arena, .{ .operations = ops });
                }

                var special_opt: ?EnemySpecial = null;
                if (std.mem.eql(u8, eid, "red_soldier_ant")) {
                    const a_shift: isize = @as(isize, @intCast((try battle_ground.areaDirectory(e.raw, area_base)).directory)) - 0x16650;
                    const sp_atk = try std.fmt.allocPrint(arena, "{s}/special_attack", .{melee_prefix});
                    const sp_hrt = try std.fmt.allocPrint(arena, "{s}/special_hurt", .{melee_prefix});
                    for ([2]struct { addr: u32, key: []const u8 }{
                        .{ .addr = 0x800A5460, .key = sp_atk },
                        .{ .addr = 0x800A5550, .key = sp_hrt },
                    }) |item| {
                        const off: usize = @intCast(@as(isize, @intCast(item.addr - area_base)) + a_shift);
                        const ops = try ir.stream(arena, e.raw, off, tab_off, area_base);
                        const comp = try ir.compileOperations(arena, ops, melee_prefix, local_eff, eid);
                        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredAntSpecial;
                        const prog: ir.Program = .{ .id = item.key, .instructions = comp.instructions.? };
                        try lib.addProgram(prog);
                        try enemy_progs.append(arena, prog);
                        try m_roots.append(arena, .{ .operations = ops });
                    }
                    special_opt = .{ .attack_program = sp_atk, .hurt_program = sp_hrt };
                }

                if (std.mem.eql(u8, eid, "strong_arm")) {
                    const c_shift: isize = @as(isize, @intCast((try battle_ground.areaDirectory(e.raw, area_base)).directory)) - 0x16DC4;
                    const jp10_tail: isize = if (layout.id == .japan_original) -4 else 0;
                    const fb_k = try std.fmt.allocPrint(arena, "{s}/fallback", .{melee_prefix});
                    const ap_k = try std.fmt.allocPrint(arena, "{s}/approach", .{melee_prefix});
                    const lf_k = try std.fmt.allocPrint(arena, "{s}/lift", .{melee_prefix});
                    const ln_k = try std.fmt.allocPrint(arena, "{s}/launch", .{melee_prefix});
                    for ([4]struct { addr: u32, key: []const u8, extra: isize }{
                        .{ .addr = 0x800A5424, .key = fb_k, .extra = 0 },
                        .{ .addr = 0x800A5528, .key = ap_k, .extra = jp10_tail },
                        .{ .addr = 0x800A555C, .key = lf_k, .extra = jp10_tail },
                        .{ .addr = 0x800A5578, .key = ln_k, .extra = jp10_tail },
                    }) |item| {
                        const off: usize = @intCast(@as(isize, @intCast(item.addr - area_base)) + c_shift + item.extra);
                        const ops = try ir.stream(arena, e.raw, off, tab_off, area_base);
                        const comp = try ir.compileOperations(arena, ops, melee_prefix, local_eff, eid);
                        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredStrongArmCoop;
                        const prog: ir.Program = .{ .id = item.key, .instructions = comp.instructions.? };
                        try lib.addProgram(prog);
                        try enemy_progs.append(arena, prog);
                        try m_roots.append(arena, .{ .operations = ops });
                    }
                    cooperation_opt = .{
                        .id = eid,
                        .allies = .{ "kobold_type_1", "kobold_type_2", "kobold_type_3", "strong_arm" },
                        .fallback_program = fb_k,
                        .approach_program = ap_k,
                        .lift_program = lf_k,
                        .launch_program = ln_k,
                    };
                }

                try addAuxChildren(arena, main_body, e.raw, m_roots.items, melee_prefix, tab_va, area_base, local_eff, eid, lib, &enemy_progs, layout);
                try all_roots.appendSlice(arena, m_roots.items);
                try melee_enemies.append(arena, .{
                    .id = eid,
                    .vine_art = vine_art_opt,
                    .attack_program = m_atk,
                    .hurt_program = m_hrt,
                    .return_program = m_ret,
                    .special = special_opt,
                });
            }

            var selected: std.ArrayList(usize) = .empty;
            try selected.append(arena, 0);
            try selected.append(arena, 1);
            for (all_roots.items) |rt| {
                for (rt.operations) |op| {
                    if (op.op == 4) try appendUniqueUsize(arena, &selected, op.args[0]);
                }
            }
            const melee_slash = try std.fmt.allocPrint(arena, "melee/{s}/", .{eid});
            var pit = lib.programs.valueIterator();
            while (pit.next()) |prog| {
                if (!std.mem.startsWith(u8, prog.id, melee_slash)) continue;
                for (prog.instructions) |ins| {
                    if (ins != .command) continue;
                    switch (ins.command) {
                        .animation => |a| try appendUniqueUsize(arena, &selected, a),
                        .child => |c| if (std.mem.eql(u8, c.resource, eid)) try appendUniqueUsize(arena, &selected, c.animation),
                        else => {},
                    }
                }
            }
            if (std.mem.eql(u8, eid, "ivy") or std.mem.eql(u8, eid, "mad_ivy")) {
                try appendUniqueUsize(arena, &selected, 10);
                try appendUniqueUsize(arena, &selected, 11);
                try appendUniqueUsize(arena, &selected, 12);
            }
            const res = try ir.animationResource(arena, eid, e.raw, selected.items, e.section_off, e.base, null, e.anim_table_end_opt);
            try lib.mergeResource(res);
        }

        try counter_enemies.append(arena, binding);
    }

    // shared_impacts (82 poses) for counter/parry/melee
    var shared_anims: std.ArrayList(usize) = .empty;
    var p_it = lib.programs.valueIterator();
    while (p_it.next()) |p| {
        if (!std.mem.startsWith(u8, p.id, "counter/") and
            !std.mem.startsWith(u8, p.id, "parry/") and
            !std.mem.startsWith(u8, p.id, "melee/") and
            !std.mem.startsWith(u8, p.id, "cover/")) continue;
        for (p.instructions) |ins| {
            if (ins == .command and ins.command == .child and std.mem.eql(u8, ins.command.child.resource, "shared_impacts")) {
                try appendUniqueUsize(arena, &shared_anims, ins.command.child.animation);
            }
        }
    }
    const sec0 = try catalog.toOffset(battle_bin_base, try catalog.readU32(battle_bin, 0), battle_bin.len);
    const shared_res = try ir.animationResource(arena, "shared_impacts", battle_bin, shared_anims.items, sec0, battle_bin_base, null, null);
    try lib.mergeResource(shared_res);

    return .{
        .defenders = try defenders.toOwnedSlice(arena),
        .enemies = try counter_enemies.toOwnedSlice(arena),
        .parries = .{
            .attackers = try parry_attackers.toOwnedSlice(arena),
            .defenders = try parry_defenders.toOwnedSlice(arena),
        },
        .melee = .{
            .enemies = try melee_enemies.toOwnedSlice(arena),
            .party_reactions = try party_reactions.toOwnedSlice(arena),
        },
        .cover = cover,
        .cooperation = cooperation_opt.?,
    };
}

fn readCriticalCamera(main_body: []const u8, layout: ps1.MainLayout) !CriticalCamera {
    const off: usize = @intCast(layout.data(0x8016C7E4) - main_base);
    var target = try CriticalCameraTarget.read(main_body, off, 0);
    const z_hi = try catalog.vword(main_body, main_base, layout.battleCode(0x800F6314)) & 65535;
    const z_lo = try catalog.vword(main_body, main_base, layout.battleCode(0x800F6318)) & 65535;
    target.focus[2] = @bitCast((z_hi << 16) | z_lo);
    const upd_w = try catalog.vword(main_body, main_base, layout.battleCode(0x800F6330));
    return .{ .updates = upd_w & 65535, .target = target };
}

fn buildPartyRangedOrMelee(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    enemies: []const ResolvedEnemy,
    battle_bin: []const u8,
    melee: bool,
    include_later: bool,
    lib: *ir.ActorLibrary,
    layout: ps1.MainLayout,
) !AttackerFamily {
    var bindings: std.ArrayList(AttackerBinding) = .empty;
    var local_progs: std.ArrayList(ir.Program) = .empty;

    for (roster) |rec| {
        const weapon_va = try catalog.vword(main_body, main_base, layout.data(0x80165890) + 4 * @as(u32, rec.weapon_id));
        const weapon_off = try catalog.toOffset(main_base, weapon_va, main_body.len);
        const w_range = main_body[weapon_off + (if (layout.id.isJapanese()) @as(usize, 0x4A) else 0x56)];
        if (!melee and w_range != 2) continue;

        const id = try @import("characters.zig").stableKey(arena, rec.id, rec.name.?);
        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{rec.sprite_file.?});
        const raw = try files.get(ppath);
        const tab = readU32(raw, 32);
        const prefix = try std.fmt.allocPrint(arena, "{s}{s}", .{ if (melee) "party_melee/" else "ranged/", id });

        var atk_roots: [2]ir.RootScript = undefined;
        var staged_progs: std.ArrayList(ir.Program) = .empty;

        const atk_key = try std.fmt.allocPrint(arena, "{s}/attack", .{prefix});
        const ret_key = try std.fmt.allocPrint(arena, "{s}/return", .{prefix});
        for ([2]struct { slot: usize, key: []const u8, idx: usize }{
            .{ .slot = 1, .key = atk_key, .idx = 0 },
            .{ .slot = 4, .key = ret_key, .idx = 1 },
        }) |item| {
            const ops = try ir.stream(arena, raw, readU32(raw, tab + 4 * item.slot), tab, 0);
            const comp = try ir.compileOperations(arena, ops, prefix, &.{}, id);
            if (comp.has_unsupported or comp.instructions == null) return error.UnloweredPartyAttacker;
            try staged_progs.append(arena, .{ .id = item.key, .instructions = comp.instructions.? });
            atk_roots[item.idx] = .{ .operations = ops };
        }

        const atk_children = try ir.auxiliaryScriptsForLayout(arena, raw, main_body, &atk_roots, null, 0, layout);
        var has_member_child = false;
        for (atk_children) |ch| {
            if (std.mem.eql(u8, ch.resource, "member")) {
                has_member_child = true;
                break;
            }
        }
        if (melee and w_range == 2 and has_member_child) continue;
        if (!melee and !has_member_child) continue;

        var all_roots: std.ArrayList(ir.RootScript) = .empty;
        try all_roots.appendSlice(arena, &atk_roots);

        const hrt_key = try std.fmt.allocPrint(arena, "{s}/hurt", .{prefix});
        const crit_key = try std.fmt.allocPrint(arena, "{s}/critical_hurt", .{prefix});
        var supported_reactions = true;
        for ([2]struct { slot: usize, key: []const u8 }{
            .{ .slot = 2, .key = hrt_key },
            .{ .slot = 8, .key = crit_key },
        }) |item| {
            const ops = try ir.stream(arena, raw, readU32(raw, tab + 4 * item.slot), tab, 0);
            const comp = try ir.compileOperations(arena, ops, prefix, &.{}, id);
            if (comp.has_unsupported or comp.effects.len > 0) {
                if (melee and w_range == 2 and !comp.has_unsupported and comp.effects.len == 1 and std.mem.eql(u8, comp.effects[0], "palette_cycle")) {
                    supported_reactions = false;
                    break;
                }
                return error.UnloweredPartyReaction;
            }
            try staged_progs.append(arena, .{ .id = item.key, .instructions = comp.instructions.? });
            try all_roots.append(arena, .{ .operations = ops });
        }
        if (!supported_reactions) continue;

        const all_children = try ir.auxiliaryScriptsForLayout(arena, raw, main_body, all_roots.items, null, 0, layout);
        for (all_children) |ch| {
            const clean_key = try replaceColonWithUnderscore(arena, ch.id);
            const child_id = try std.fmt.allocPrint(arena, "{s}/auxiliary/{s}", .{ prefix, clean_key });
            const comp = try ir.compileOperations(
                arena,
                ch.operations,
                if (std.mem.eql(u8, ch.resource, "member")) prefix else null,
                &.{},
                id,
            );
            if (comp.has_unsupported or comp.instructions == null) return error.UnloweredPartyChild;
            try staged_progs.append(arena, .{ .id = child_id, .instructions = comp.instructions.? });
        }

        var selected: std.ArrayList(usize) = .empty;
        try selected.append(arena, 0);
        for (staged_progs.items) |prog| {
            if (std.mem.endsWith(u8, prog.id, "/hurt") or
                std.mem.endsWith(u8, prog.id, "/critical_hurt") or
                std.mem.indexOf(u8, prog.id, "/auxiliary/shared_") != null) continue;
            for (prog.instructions) |ins| {
                if (ins != .command) continue;
                switch (ins.command) {
                    .animation => |a| try appendUniqueUsize(arena, &selected, a),
                    .child => |c| if (std.mem.eql(u8, c.resource, id)) try appendUniqueUsize(arena, &selected, c.animation),
                    else => {},
                }
            }
        }
        const res = try ir.animationResource(arena, id, raw, selected.items, null, 0, null, null);
        try lib.mergeResource(res);

        for (staged_progs.items) |prog| {
            try lib.addProgram(prog);
            try local_progs.append(arena, prog);
        }
        try bindings.append(arena, .{
            .id = id,
            .attack_program = atk_key,
            .return_program = ret_key,
            .hurt_program = hrt_key,
            .critical_hurt_program = crit_key,
        });
    }

    // Enemy dodges (`flags & 4`)
    var dodges: std.ArrayList(DodgeBinding) = .empty;
    for (enemies) |e| {
        if (!include_later and e.spec.region != 'a' and e.spec.region != 'b' and e.spec.region != 'c') continue;
        if ((readU16(e.raw, e.record_off + 0x26) & 4) == 0) continue;
        const eid = e.spec.id;
        const tab_va = readU32(e.raw, e.record_off + 40);
        const tab_off: usize = @intCast(tab_va - area_base);
        const addr_off = try battle_ground.ptr(e.raw, tab_off + 12, area_base);
        const ops = try ir.stream(arena, e.raw, addr_off, tab_off, area_base);
        const key = try std.fmt.allocPrint(arena, "{s}{s}", .{ if (melee) "party_melee/dodge/" else "ranged/dodge/", eid });
        const comp = try ir.compileOperations(arena, ops, key, &.{}, eid);
        if (comp.has_unsupported or comp.effects.len > 0) return error.UnloweredEnemyDodge;
        const prog: ir.Program = .{ .id = key, .instructions = comp.instructions.? };
        try lib.addProgram(prog);
        try local_progs.append(arena, prog);

        if (melee) {
            const d_roots = [_]ir.RootScript{.{ .operations = ops }};
            try addAuxChildren(arena, main_body, e.raw, &d_roots, key, tab_va, area_base, &.{}, eid, lib, &local_progs, layout);
        }

        var selected: std.ArrayList(usize) = .empty;
        try selected.append(arena, 0);
        try selected.append(arena, 1);
        for (prog.instructions) |ins| {
            if (ins == .command and ins.command == .animation) {
                try appendUniqueUsize(arena, &selected, ins.command.animation);
            }
        }
        const res = try ir.animationResource(arena, eid, e.raw, selected.items, e.section_off, area_base, null, null);
        try lib.mergeResource(res);
        try dodges.append(arena, .{ .id = eid, .response_program = key });
    }

    // shared_impacts with extended pose_table_end (98 poses)
    var shared_anims: std.ArrayList(usize) = .empty;
    for (local_progs.items) |prog| {
        for (prog.instructions) |ins| {
            if (ins == .command and ins.command == .child and std.mem.eql(u8, ins.command.child.resource, "shared_impacts")) {
                try appendUniqueUsize(arena, &shared_anims, ins.command.child.animation);
            }
        }
    }
    const sec0 = try catalog.toOffset(battle_bin_base, try catalog.readU32(battle_bin, 0), battle_bin.len);
    const f_count = readU16(battle_bin, sec0 + 2);
    const ft_off = try battle_ground.ptr(battle_bin, sec0 + 20, battle_bin_base);
    var pose_end: usize = battle_bin.len;
    for (0..f_count) |fi| {
        const fo = try battle_ground.ptr(battle_bin, ft_off + 4 * fi, battle_bin_base);
        pose_end = @min(pose_end, fo);
    }
    const shared_res = try ir.animationResource(arena, "shared_impacts", battle_bin, shared_anims.items, sec0, battle_bin_base, pose_end, null);
    try lib.mergeResource(shared_res);

    sort.byField(AttackerBinding, "id", bindings.items);
    sort.byField(DodgeBinding, "id", dodges.items);

    return .{
        .attackers = try bindings.toOwnedSlice(arena),
        .dodges = try dodges.toOwnedSlice(arena),
        .critical_camera = try readCriticalCamera(main_body, layout),
    };
}

pub const Phase2b1Result = struct {
    physical: []const PhysicalTechnique,
    counter: CounterSection,
};

pub fn buildPhase2b1(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
) !Phase2b1Result {
    return buildPhase2b1ForLayout(arena, main_body, roster, files, battle_bin, lib, .reference);
}

pub fn buildPhase2b1ForLayout(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
    layout: ps1.MainLayout,
) !Phase2b1Result {
    const enemies = try resolveRecipientEnemies(arena, files);
    const physical = try buildPhysicalRunes(arena, main_body, roster, files, enemies, battle_bin, lib, layout);
    const ctr = try buildCounterActors(arena, main_body, roster, files, enemies, battle_bin, lib, layout);
    const ranged = try buildPartyRangedOrMelee(arena, main_body, roster, files, enemies, battle_bin, false, false, lib, layout);
    const party_melee = try buildPartyRangedOrMelee(arena, main_body, roster, files, enemies, battle_bin, true, true, lib, layout);

    var return_map = std.StringHashMap([]const u8).init(arena);
    for (ranged.attackers) |a| try return_map.put(a.id, a.return_program);
    for (party_melee.attackers) |a| try return_map.put(a.id, a.return_program);
    for (roster) |rec| {
        if (rec.name == null or rec.sprite_file == null) continue;
        const cid = try @import("characters.zig").stableKey(arena, rec.id, rec.name.?);
        if (!std.mem.eql(u8, cid, "clive")) continue;
        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{rec.sprite_file.?});
        const raw = try files.get(ppath);
        const tab = readU32(raw, 32);
        const addr = readU32(raw, tab + 16);
        const ops = try ir.stream(arena, raw, addr, tab, 0);
        const comp = try ir.compileOperations(arena, ops, null, &.{}, "clive");
        if (comp.has_unsupported or comp.effects.len > 0 or comp.instructions == null) return error.UnloweredPartyReturn;
        try lib.addProgram(.{ .id = "party_reaction/clive/return", .instructions = comp.instructions.? });
        try return_map.put("clive", "party_reaction/clive/return");
        break;
    }
    for (ctr.melee.party_reactions) |*pr| {
        pr.return_program = return_map.get(pr.id);
    }

    return .{
        .physical = physical,
        .counter = .{
            .defenders = ctr.defenders,
            .enemies = ctr.enemies,
            .parries = ctr.parries,
            .melee = ctr.melee,
            .cover = ctr.cover,
            .cooperation = ctr.cooperation,
            .ranged = ranged,
            .party_melee = party_melee,
        },
    };
}

pub fn writeActorPacket(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir_path: []const u8,
    filename: []const u8,
    comptime buildPacket: anytype,
) !void {
    if (std.mem.indexOf(u8, out_dir_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_dir_path, "assets_zig") != null)
    {
        return error.RefusedStagingWrite;
    }

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const exe = try ps1.executables(io, arena, image, entries);
    defer exe.deinit(arena);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    const play_resources = try catalog.loadPlayResourcesForRelease(io, arena, image, entries, exe.profile.id);
    const char_out = try characters.compileForRelease(arena, exe, play_resources);

    var files = DiscFileCache.init(io, gpa, image, entries);
    defer files.deinit();

    const battle_bin = try files.get("DATA/00_INIT/BATTLE.BIN");

    const packet = try buildPacket(arena, exe.main.body, char_out.templates.templates, &files, battle_bin, layout);
    const zon_bytes = try zon.stringifyAlloc(gpa, packet);
    defer gpa.free(zon_bytes);

    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_dir_path, .{});
    defer out_dir.close(io);
    try out_dir.writeFile(io, .{ .sub_path = filename, .data = zon_bytes });
}

fn buildPhysicalPacket(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *DiscFileCache,
    battle_bin: []const u8,
    layout: ps1.MainLayout,
) !Phase2b1Packet {
    var lib = ir.ActorLibrary.init(arena);
    defer lib.deinit();

    const built = try buildPhase2b1ForLayout(arena, main_body, roster, files, battle_bin, &lib, layout);

    const progs = try lib.sortedPrograms();
    const res = try lib.sortedResources();
    const prog_schema = try ir.programSchema(arena, progs, 8);

    return .{
        .programs = .{ .schema = prog_schema, .programs = progs },
        .animations = .{ .schema = "suikoden-actor-animations/1", .resources = res },
        .physical = built.physical,
        .counter = built.counter,
    };
}

pub fn compilePhase2b1ToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir_path: []const u8,
) !void {
    return writeActorPacket(io, gpa, image, entries, out_dir_path, "unites_2b1.zon", buildPhysicalPacket);
}

test "actor camera targets preserve signed Q12 values and reject truncated blocks" {
    var bytes: [49]u8 = @splat(0);
    std.mem.writeInt(i32, bytes[1..5], -4097, .little);
    std.mem.writeInt(i32, bytes[45..49], 8192, .little);
    const raw = try CriticalCameraTarget.read(&bytes, 1, 0);
    const interpreted = try CriticalCameraTarget.read(&bytes, 1, 12);
    try std.testing.expectEqual(-4097, raw.focus[0]);
    try std.testing.expectEqual(-2, interpreted.focus[0]);
    try std.testing.expectEqual(2, interpreted.scale[2]);
    try std.testing.expectError(error.CameraBlockOutOfBounds, CriticalCameraTarget.read(&bytes, 2, 0));
}

test "recipient order count matches 21 Phase 2B-1 enemies" {
    try std.testing.expectEqual(@as(usize, 21), recipient_order.len);
}
