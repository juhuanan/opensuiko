//! Dedicated native character & gameplay data compiler CLI (C1-C8).
//!
//! Separate from `main.zig` so active room/event/audio compiler WIP cannot
//! block C1-C8 native builds or parity verification. Always emits candidate
//! outputs to isolated directories and refuses any write under `accepted` or
//! `assets_zig`.
const std = @import("std");
const catalog = @import("catalog.zig");
const characters = @import("characters.zig");
const disc = @import("disc.zig");
const growth = @import("growth.zig");
const item_tables = @import("item_tables.zig");
const ps1 = @import("ps1_release.zig");
const ledger = @import("ledger.zig");
const magic = @import("magic.zig");
const party_catalogue = @import("party_catalogue.zig");
const preparation = @import("preparation.zig");
const services = @import("services.zig");

const Options = struct {
    disc_path: ?[]const u8 = null,
    catalog_path: ?[]const u8 = null,
    admission_path: []const u8 = "../kit/data/curated/item_runtime_admission.zon",
    magic_catalogue_path: []const u8 = "assets/magic_actions/catalogue.zon",
    items_zig_path: []const u8 = "src/items.zig",
    menu_lists_path: []const u8 = "assets/combat_systems/menu_lists.zon",
    item_progression_path: []const u8 = "assets/campaign/middle/item_progression.zon",

    characters_dir: ?[]const u8 = null,
    item_tables_dir: ?[]const u8 = null,
    growth_dir: ?[]const u8 = null,
    preparation_dir: ?[]const u8 = null,
    magic_dir: ?[]const u8 = null,
    party_catalogue_dir: ?[]const u8 = null,
    ledger_dir: ?[]const u8 = null,
    services_dir: ?[]const u8 = null,
    service_catalog_dir: ?[]const u8 = null,
    all_dir: ?[]const u8 = null,
};

fn guardOutputPath(path: []const u8) !void {
    if (std.mem.indexOf(u8, path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, path, "assets_zig") != null)
    {
        return error.RefusedStagingWrite;
    }
}

fn writeCandidate(io: std.Io, dir_path: []const u8, file_name: []const u8, data: []const u8) !void {
    try guardOutputPath(dir_path);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(io, dir_path, .{});
    defer dir.close(io);
    try dir.writeFile(io, .{ .sub_path = file_name, .data = data });
}

fn readCwdFile(io: std.Io, allocator: std.mem.Allocator, path: []const u8, limit: usize) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(limit));
}

pub fn run(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    var opts: Options = .{};

    const value_flags = [_]struct { []const u8, []const u8 }{
        .{ "--disc", "disc_path" },
        .{ "--catalog", "catalog_path" },
        .{ "--admission", "admission_path" },
        .{ "--magic-catalogue", "magic_catalogue_path" },
        .{ "--items-zig", "items_zig_path" },
        .{ "--menu-lists", "menu_lists_path" },
        .{ "--item-progression", "item_progression_path" },
        .{ "--characters", "characters_dir" },
        .{ "--item-tables", "item_tables_dir" },
        .{ "--growth", "growth_dir" },
        .{ "--preparation", "preparation_dir" },
        .{ "--magic", "magic_dir" },
        .{ "--party-catalogue", "party_catalogue_dir" },
        .{ "--ledger", "ledger_dir" },
        .{ "--services", "services_dir" },
        .{ "--service-catalog", "service_catalog_dir" },
        .{ "--all", "all_dir" },
    };

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        var matched = false;
        inline for (value_flags) |flag| {
            if (std.mem.eql(u8, arg, flag[0])) {
                if (i + 1 >= args.len) return error.InvalidArguments;
                i += 1;
                @field(opts, flag[1]) = args[i];
                matched = true;
                break;
            }
        }
        if (!matched) return error.InvalidArguments;
    }

    const need_any = opts.all_dir != null or opts.characters_dir != null or
        opts.item_tables_dir != null or opts.growth_dir != null or
        opts.preparation_dir != null or opts.magic_dir != null or
        opts.party_catalogue_dir != null or opts.ledger_dir != null or
        opts.services_dir != null or opts.service_catalog_dir != null;
    if (!need_any) return error.InvalidArguments;

    const ctx = disc.Context{
        .io = init.io,
        .allocator = arena,
        .environ = init.environ_map,
    };
    var image = try disc.resolve(ctx, opts.disc_path);
    defer image.close(init.io);

    const entries = try catalog.inputCatalog(init.io, arena, &image, opts.catalog_path);
    const executable = try ps1.executables(init.io, arena, &image, entries);
    defer executable.deinit(arena);
    const main_exe = executable.main;
    if (executable.profile.id.isJapanese() and
        (opts.all_dir != null or opts.preparation_dir != null or opts.magic_dir != null or opts.ledger_dir != null))
    {
        std.log.err("Preparation, magic and ledger do not yet support {t}.", .{executable.profile.id});
        return error.UnsupportedGameplayLayout;
    }
    const main_layout: ?ps1.MainLayout = if (!executable.profile.id.isJapanese())
        try ps1.MainLayout.forRelease(executable.profile.id)
    else
        null;

    // Lazy shared stages compiled once per invocation as required.
    const play_resources = if (opts.all_dir != null or opts.characters_dir != null or opts.preparation_dir != null or opts.magic_dir != null or opts.party_catalogue_dir != null)
        try catalog.loadPlayResourcesForRelease(init.io, arena, &image, entries, executable.profile.id)
    else
        null;

    const roster_out = if (opts.all_dir != null or opts.characters_dir != null or opts.preparation_dir != null or opts.magic_dir != null or opts.party_catalogue_dir != null)
        try characters.compileForRelease(arena, executable, play_resources.?)
    else
        null;

    const table_layout: ?ps1.PartyLayout = if (opts.all_dir != null or opts.item_tables_dir != null or opts.preparation_dir != null or opts.magic_dir != null or (opts.party_catalogue_dir != null and !executable.profile.id.isJapanese()))
        try ps1.PartyLayout.forRelease(executable.profile.id)
    else
        null;
    const tables_out = if (table_layout) |layout| try item_tables.compileForLayout(arena, main_exe.body, layout) else null;

    const prep_data = if (opts.all_dir != null or opts.preparation_dir != null or opts.magic_dir != null)
        try preparation.compileForLayout(arena, main_exe.body, roster_out.?.templates, tables_out.?, play_resources.?, main_layout.?)
    else
        null;

    // C1: Character templates
    if (opts.characters_dir orelse opts.all_dir) |out_dir| {
        const bytes = try characters.emitZon(arena, roster_out.?);
        try writeCandidate(init.io, out_dir, "character_templates.zon", bytes);
    }

    // C2: Item, equipment, weapon, rune, spell-name and unite tables
    if (opts.item_tables_dir orelse opts.all_dir) |out_dir| {
        const bytes = try item_tables.emitZon(arena, tables_out.?);
        try writeCandidate(init.io, out_dir, "item_tables.zon", bytes);
    }

    // C3: Growth and progression tables
    if (opts.growth_dir orelse opts.all_dir) |out_dir| {
        const layout = try growth.Layout.forRelease(executable.profile.id);
        const g_tables = try growth.compileTables(main_exe.body, executable.boot.body, layout);
        try writeCandidate(init.io, out_dir, "growth_rules.zon", try growth.emitGrowthZon(arena, g_tables, layout));
        try writeCandidate(init.io, out_dir, "exp_award.zon", try growth.emitExpAwardZon(arena, g_tables, layout));
    }

    // C4: Weapons and equipment preparation
    if (opts.preparation_dir orelse opts.all_dir) |out_dir| {
        const cw = try preparation.emitCharacterWeaponsZon(arena, prep_data.?);
        try writeCandidate(init.io, out_dir, "character_weapons.zon", cw);
    }

    // C5: Magic and rune definitions
    if (opts.magic_dir orelse opts.all_dir) |out_dir| {
        const magic_bytes = try readCwdFile(init.io, arena, opts.magic_catalogue_path, 4 * 1024 * 1024);
        const m_out = try magic.compileForLayout(arena, main_exe, tables_out.?, prep_data.?.runes, magic_bytes, main_layout.?);
        try writeCandidate(init.io, out_dir, "spell_rules.zon", try magic.emitSpellRulesZon(arena, m_out));
        try writeCandidate(init.io, out_dir, "crystals.zon", try magic.emitCrystalsZon(arena, m_out));
    }

    // C6: Character catalogue
    if (opts.party_catalogue_dir orelse opts.all_dir) |out_dir| {
        const facts = if (executable.profile.id.isJapanese())
            try party_catalogue.japanese(arena, executable.profile.id, main_exe.body, roster_out.?.templates, play_resources.?)
        else
            try party_catalogue.build(arena, main_exe.body, roster_out.?.templates, tables_out.?, play_resources.?, table_layout.?);
        try writeCandidate(init.io, out_dir, "catalogue.zon", try party_catalogue.emitZon(arena, facts));
    }

    // C7: Item identity and ownership ledger
    if (opts.ledger_dir orelse opts.all_dir) |out_dir| {
        const adm_bytes = try readCwdFile(init.io, arena, opts.admission_path, 2 * 1024 * 1024);
        const ledger_bytes = try ledger.compile(init.io, arena, &image, adm_bytes);
        const items_zig_bytes = try readCwdFile(init.io, arena, opts.items_zig_path, 2 * 1024 * 1024);
        const menu_bytes = try readCwdFile(init.io, arena, opts.menu_lists_path, 4 * 1024 * 1024);
        const prog_bytes = try readCwdFile(init.io, arena, opts.item_progression_path, 4 * 1024 * 1024);
        const report = try ledger.verifyAdmissionCoverage(arena, ledger_bytes, adm_bytes, items_zig_bytes, menu_bytes, prog_bytes);
        try writeCandidate(init.io, out_dir, "item_shared_ledger.zon", ledger_bytes);
        try writeCandidate(init.io, out_dir, "ledger_verification.zon", try ledger.emitVerificationZon(arena, report));
    }

    // C8: Shops and service definitions
    const full_services = opts.services_dir orelse opts.all_dir;
    if (full_services != null or opts.service_catalog_dir != null) {
        const svc_out = try services.compile(init.io, arena, &image, entries, executable);
        const catalog_bytes = try services.emitServicesCatalogZon(arena, svc_out.service_catalog);
        if (opts.service_catalog_dir) |catalog_dir| try writeCandidate(init.io, catalog_dir, "services.zon", catalog_bytes);
        const out_dir = full_services orelse return;
        const shop = try @import("items.zig").compile(init.io, arena, &image, entries);
        try writeCandidate(init.io, out_dir, "items.zon", shop.rules);
        try writeCandidate(init.io, out_dir, "items.provenance.zon", shop.provenance);
        try writeCandidate(init.io, out_dir, "inn.zon", try services.emitInnZon(arena, svc_out.inn_rules));
        try writeCandidate(init.io, out_dir, "inn.provenance.zon", try services.emitInnProvenanceZon(arena, svc_out));
        try writeCandidate(init.io, out_dir, "services.zon", catalog_bytes);
    }
}
