//! Native item identity packet compiler -- the Zig counterpart of the
//! ledger output of `kit/tools/generate_item_ledger.py` (the packet that
//! `game/assets/campaign_policies/item_shared_ledger.json` tracks). The
//! Python tool stays the reference oracle; `make test-ledger-compiler`
//! cmps this output against the tracked packet byte-for-byte.
//!
//! The identity layer is the point of this exporter: the disc-derived
//! item rows are validated against the reviewed admission fingerprint
//! (`identity_metadata_sha256`, the `export_common.canonical` form --
//! sorted keys, compact separators -- hashed through `identity.zig`),
//! the packet embeds the admission's engine/source/blockers subtrees
//! verbatim, and the whole packet is sealed with the version-1 semantic
//! wire digest (`identity_digest`, FNV-1a over a packed binary form).
//!
//! The Python tool's other outputs -- the items.zig enum regeneration,
//! catalogue/vocabulary/progression pin surgery and the generation report
//! -- are tracked-source regeneration, not content compilation, and stay
//! with the Python tool.

const std = @import("std");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");

const schema_name = "suikoden-item-shared-ledger/1";
const admission_schema = "suikoden-item-runtime-admission/1";

const categories = [10][]const u8{
    "equipment_head",       "equipment_body",  "equipment_shield", "equipment_feet_or_accessory",
    "consumable",           "stat_rune_piece", "key_tool",         "weapon_fragment",
    "appraised_decoration", "key_item",
};
const operations = [5][]const u8{ "shared_acquire", "shared_remove", "shared_query", "transfer_check", "consume_preview" };

const Category = enum {
    equipment_head,
    equipment_body,
    equipment_shield,
    equipment_feet_or_accessory,
    consumable,
    stat_rune_piece,
    key_tool,
    weapon_fragment,
    appraised_decoration,
    key_item,
};
const Ownership = enum { personal_equipment, usable_bundle, usable_tool, weapon_attachment, appraisal, shared_key };
const EquipmentSlot = enum { head, body, shield, feet_or_accessory };
const Fragment = enum { fire, water, wind, thunder, earth };
const Operation = enum { shared_acquire, shared_remove, shared_query, transfer_check, consume_preview };
const Effect = enum { shared_acquire, shared_remove, deposit_identified };
const OperationStatus = enum { bound, bound_to_storage_owner, blocked };
const ControllerKind = enum { unbound, items_enum };
const UnboundReason = enum { unsupported, no_items_enum_member, appraisal_state_unsupported, use_count_mismatch, ambiguous_name };

fn enumOf(comptime T: type, value: []const u8) !T {
    return std.meta.stringToEnum(T, value) orelse error.AdmissionFieldInvalid;
}
const fragments = [5][]const u8{ "fire", "water", "wind", "thunder", "earth" };
const effects = [3][]const u8{ "shared_acquire", "shared_remove", "deposit_identified" };
const statuses = [3][]const u8{ "bound", "bound_to_storage_owner", "blocked" };
/// REASONS from the generator; index 0 is the None entry (items_enum).
const reason_unbound: u8 = 1;

pub const Error = error{
    AdmissionFieldMissing,
    AdmissionFieldInvalid,
    UnsupportedAdmissionSchema,
    InvalidRuntimeAdmission,
    InvalidWeaponFragments,
    UnknownAppraisalFamily,
    UnknownEquipmentClass,
    HandlerOutsideCodeTable,
    IdentityCollision,
    MetadataDigestMismatch,
    MainSourceMismatch,
    ValueKindUnsupported,
    OutOfMemory,
};

const Row = struct {
    id: []const u8,
    source_item_id: u16,
    label: []const u8,
    category: []const u8,
    ownership: []const u8,
    price: u32,
    max_uses: u8,
    usable: bool,
    requires_target: bool,
    battle_usable: bool,
    appraisal_tier: u8,
    equipment_slot: ?[]const u8,
    equipment_type_mask: u8,
    weapon_fragment: ?[]const u8,
    duplicate_label: bool,
    supported_operations: []const []const u8,
    controller_admitted: bool,
    tag: []const u8,
};

fn indexOf(comptime table: []const []const u8, value: []const u8) ?usize {
    for (table, 0..) |entry, i| {
        if (std.mem.eql(u8, entry, value)) return i;
    }
    return null;
}

fn appendText(data: *std.ArrayList(u8), allocator: std.mem.Allocator, value: []const u8, width: u8) !void {
    const raw = value;
    if (width == 1) {
        try data.append(allocator, @intCast(raw.len));
    } else {
        try data.append(allocator, @intCast(raw.len & 0xFF));
        try data.append(allocator, @intCast(raw.len >> 8));
    }
    try data.appendSlice(allocator, raw);
}

/// The version-1 semantic wire digest (`generate_item_ledger.identity_digest`),
/// checked independently by the native catalogue.
fn identityDigest(allocator: std.mem.Allocator, rows: []const Row, shared_capacity: u8, source_operations: []const WireOperation, category_counts: []const u16) ![]const u8 {
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(allocator);
    try data.append(allocator, @intCast(rows.len & 0xFF));
    try data.append(allocator, @intCast(rows.len >> 8));
    for (rows) |row| {
        const category_index = indexOf(&categories, row.category) orelse return error.AdmissionFieldInvalid;
        const ownership_index = ownershipIndex(row.ownership) orelse return error.AdmissionFieldInvalid;
        try data.append(allocator, @intCast(row.source_item_id & 0xFF));
        try data.append(allocator, @intCast(row.source_item_id >> 8));
        try data.append(allocator, @intCast(category_index + 1));
        try data.append(allocator, @intCast(ownership_index + 1));
        try data.appendSlice(allocator, &.{ @intCast(row.price & 0xFF), @intCast((row.price >> 8) & 0xFF), @intCast((row.price >> 16) & 0xFF), @intCast(row.price >> 24) });
        try data.append(allocator, row.max_uses);
        const bool_pack: u8 = @as(u8, @intFromBool(row.usable)) |
            (@as(u8, @intFromBool(row.requires_target)) << 1) |
            (@as(u8, @intFromBool(row.battle_usable)) << 2) |
            (@as(u8, @intFromBool(row.duplicate_label)) << 3);
        try data.append(allocator, bool_pack);
        try data.append(allocator, row.equipment_type_mask);
        try data.append(allocator, row.appraisal_tier);
        const fragment_index: u8 = if (row.weapon_fragment) |element|
            @intCast((indexOf(&fragments, element) orelse return error.AdmissionFieldInvalid) + 1)
        else
            0;
        try data.append(allocator, fragment_index);
        try data.append(allocator, @intFromBool(row.controller_admitted));
        try data.append(allocator, if (row.controller_admitted) 0 else reason_unbound);
        try appendText(&data, allocator, row.tag, 1);
        try appendText(&data, allocator, row.id, 1);
        try appendText(&data, allocator, row.label, 2);
        try data.append(allocator, @intCast(row.supported_operations.len));
        for (row.supported_operations) |operation| {
            try data.append(allocator, @intCast((indexOf(&operations, operation) orelse return error.AdmissionFieldInvalid) + 1));
        }
    }
    try data.append(allocator, shared_capacity);
    try data.append(allocator, @intCast(source_operations.len));
    for (source_operations) |operation| {
        try data.append(allocator, @intCast((indexOf(&effects, operation.effect) orelse return error.AdmissionFieldInvalid) + 1));
        try data.append(allocator, @intCast((indexOf(&statuses, operation.status) orelse return error.AdmissionFieldInvalid) + 1));
    }
    try data.append(allocator, @intCast(category_counts.len));
    for (category_counts, 0..) |count, i| {
        try data.append(allocator, @intCast(i + 1));
        try data.append(allocator, @intCast(count & 0xFF));
        try data.append(allocator, @intCast(count >> 8));
    }
    try data.append(allocator, 0); // degraded_runtime_tags count
    var value: u64 = 0xCBF29CE484222325;
    for (data.items) |part| {
        value = (value ^ part) *% 0x100000001B3;
    }
    return std.fmt.allocPrint(allocator, "{x:0>16}", .{value});
}

fn ownershipIndex(ownership: []const u8) ?usize {
    const table = [_][]const u8{ "personal_equipment", "usable_bundle", "usable_tool", "weapon_attachment", "appraisal", "shared_key" };
    return indexOf(&table, ownership);
}

const WireOperation = struct { effect: []const u8, status: []const u8 };
const SourceOpDoc = struct { id: []const u8, effect: []const u8, status: []const u8 };
const EngineDoc = struct {
    shared_capacity: u8,
    duplicate_acquisition: []const u8,
    append: []const u8,
    remove: []const u8,
    query: []const u8,
    uses: []const u8,
    transfer: []const u8,
    equipment_eligibility: []const u8,
    source_operations: []const SourceOpDoc,
};
const SourceDoc = struct {
    reviewed_packet_commit: []const u8,
    reviewed_packet_schema: []const u8,
    item_contracts_sha256: []const u8,
    reviewed_items_digest: []const u8,
    main_file_sha256: []const u8,
    main_image_sha256: []const u8,
};
const BlockerDoc = struct { code: []const u8, detail: []const u8 };
const FragmentRow = struct { element: []const u8, source_item_id: i64 };

const Admission = struct {
    runtime_source_ids: []const i64,
    weapon_fragments: []const FragmentRow,
    identity_metadata_sha256: []const u8,
    engine: EngineDoc,
    engine_shared_capacity: u8,
    engine_operations: []const WireOperation,
    source: SourceDoc,
    blockers: []const BlockerDoc,
};

fn parseAdmission(allocator: std.mem.Allocator, bytes: []const u8) !Admission {
    const RawAdmission = struct {
        schema: []const u8,
        source: SourceDoc,
        runtime_source_ids: []const i64,
        weapon_fragments: []const FragmentRow,
        engine: EngineDoc,
        blockers: []const BlockerDoc,
        identity_metadata_sha256: []const u8,
    };
    const doc = std.json.parseFromSliceLeaky(RawAdmission, allocator, bytes, .{ .ignore_unknown_fields = true }) catch return error.AdmissionFieldInvalid;
    if (!std.mem.eql(u8, doc.schema, admission_schema)) return error.UnsupportedAdmissionSchema;
    const ops = try allocator.alloc(WireOperation, doc.engine.source_operations.len);
    for (doc.engine.source_operations, ops) |op, *dst| {
        dst.* = .{ .effect = op.effect, .status = op.status };
    }
    return .{
        .runtime_source_ids = doc.runtime_source_ids,
        .weapon_fragments = doc.weapon_fragments,
        .identity_metadata_sha256 = doc.identity_metadata_sha256,
        .engine = doc.engine,
        .engine_shared_capacity = doc.engine.shared_capacity,
        .engine_operations = ops,
        .source = doc.source,
        .blockers = doc.blockers,
    };
}

const DuplicateGroup = struct { label: []const u8, source_item_ids: []const u16 };

const FragmentIdentityRow = struct { element: []const u8, id: []const u8, source_item_id: u16 };

const Derived = struct {
    rows: []Row,
    counts: [categories.len]u16,
    owners: [categories.len][]const u8,
    duplicates: []DuplicateGroup,
    trailing_space_ids: []const []const u8,
    fragment_rows: []FragmentIdentityRow,
};

/// `generate_item_ledger.derive_items`: the 179 disc-derived identities.
fn deriveRows(allocator: std.mem.Allocator, admission: *const Admission, body: []const u8) !Derived {
    const records = try items.itemRecords(allocator, body);
    if (records.len != 179) return error.InvalidRuntimeAdmission;
    const admitted = admission.runtime_source_ids;
    if (admitted.len == 0) return error.InvalidRuntimeAdmission;
    var seen_admitted = std.AutoHashMap(@TypeOf(admitted[0]), void).init(allocator);
    defer seen_admitted.deinit();
    for (admitted) |id| {
        if (id < 1 or id > records.len) return error.InvalidRuntimeAdmission;
        const gop = try seen_admitted.getOrPut(id);
        if (gop.found_existing) return error.InvalidRuntimeAdmission;
    }
    var fragment_map = std.AutoHashMap(u16, []const u8).init(allocator);
    defer fragment_map.deinit();
    if (admission.weapon_fragments.len != 5) return error.InvalidWeaponFragments;
    var seen_elements: [5]bool = @splat(false);
    for (admission.weapon_fragments) |row| {
        const index = indexOf(&fragments, row.element) orelse return error.InvalidWeaponFragments;
        seen_elements[index] = true;
        try fragment_map.put(@intCast(row.source_item_id), row.element);
    }
    for (seen_elements) |seen| {
        if (!seen) return error.InvalidWeaponFragments;
    }

    // Label duplicate census, in first-encounter order.
    var labels: std.StringArrayHashMapUnmanaged(u16) = .{};
    defer labels.deinit(allocator);
    for (records) |record| {
        const entry = try labels.getOrPut(allocator, record.name);
        if (!entry.found_existing) entry.value_ptr.* = 0;
        entry.value_ptr.* += 1;
    }

    const rows = try allocator.alloc(Row, records.len);
    for (records, 0..) |record, i| {
        const label = record.name;
        if (label.len == 0) return error.AdmissionFieldInvalid;
        for (label) |c| {
            if (c < 32) return error.AdmissionFieldInvalid;
        }
        const duplicate = labels.get(label).? > 1;
        var row_identity = try items.stableId(allocator, label);
        if (duplicate) {
            row_identity = try std.fmt.allocPrint(allocator, "{s}__source_{d}", .{ row_identity, record.id });
        }
        const flags = record.flags;
        const kind = record.kind;
        const equipment: u16 = flags & 0xE0;
        const tier: u8 = switch (flags & 0x7000) {
            0 => 0,
            0x1000 => 1,
            0x2000 => 2,
            0x4000 => 3,
            else => return error.UnknownAppraisalFamily,
        };
        const usable = flags & 8 != 0;
        const fragment = fragment_map.get(record.id);
        var category: []const u8 = undefined;
        var ownership: []const u8 = undefined;
        var slot: ?[]const u8 = null;
        if (equipment != 0) {
            category = switch (equipment) {
                0x80 => "equipment_head",
                0xA0 => "equipment_body",
                0xC0 => "equipment_shield",
                0xE0 => "equipment_feet_or_accessory",
                else => return error.UnknownEquipmentClass,
            };
            ownership = "personal_equipment";
            slot = category["equipment_".len..];
        } else if (tier != 0) {
            category = "appraised_decoration";
            ownership = "appraisal";
        } else if (fragment != null) {
            category = "weapon_fragment";
            ownership = "weapon_attachment";
        } else if (usable) {
            const handler: u16 = kind >> 8;
            if (handler < 1 or handler > 13) return error.HandlerOutsideCodeTable;
            if (handler <= 4) {
                category = "consumable";
                ownership = "usable_bundle";
            } else if (handler <= 10) {
                category = "stat_rune_piece";
                ownership = "usable_bundle";
            } else {
                category = "key_tool";
                ownership = "usable_tool";
            }
        } else {
            category = "key_item";
            ownership = "shared_key";
        }
        var admitted_found = false;
        for (admitted) |id| {
            if (id == record.id) admitted_found = true;
        }
        var supported: []const []const u8 = undefined;
        if (usable) {
            supported = &operations;
        } else {
            supported = operations[0..4];
        }
        rows[i] = .{
            .id = row_identity,
            .source_item_id = record.id,
            .label = label,
            .category = category,
            .ownership = ownership,
            .price = record.price,
            .max_uses = if (usable) @truncate(kind) else 0,
            .usable = usable,
            .requires_target = flags & 2 != 0,
            .battle_usable = flags & 4 != 0,
            .appraisal_tier = tier,
            .equipment_slot = slot,
            .equipment_type_mask = if (equipment != 0) @truncate(kind) else 0,
            .weapon_fragment = fragment,
            .duplicate_label = duplicate,
            .supported_operations = supported,
            .controller_admitted = admitted_found,
            .tag = row_identity,
        };
    }

    // Identity uniqueness.
    var identities = std.StringHashMap(void).init(allocator);
    defer identities.deinit();
    for (rows) |row| {
        const entry = try identities.getOrPut(row.id);
        if (entry.found_existing) return error.IdentityCollision;
    }

    var counts: [categories.len]u16 = @splat(0);
    var owners: [categories.len][]const u8 = @splat("");
    for (rows) |row| {
        const index = indexOf(&categories, row.category) orelse return error.AdmissionFieldInvalid;
        counts[index] += 1;
        if (owners[index].len != 0 and !std.mem.eql(u8, owners[index], row.ownership)) {
            return error.AdmissionFieldInvalid;
        }
        owners[index] = row.ownership;
    }
    for (counts) |count| {
        if (count == 0) return error.AdmissionFieldInvalid;
    }

    var duplicate_groups: std.ArrayList(DuplicateGroup) = .empty;
    var it = labels.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.* <= 1) continue;
        const group = try allocator.alloc(u16, entry.value_ptr.*);
        var fill: usize = 0;
        for (rows) |row| {
            if (std.mem.eql(u8, row.label, entry.key_ptr.*)) {
                group[fill] = row.source_item_id;
                fill += 1;
            }
        }
        try duplicate_groups.append(allocator, .{ .label = entry.key_ptr.*, .source_item_ids = group });
    }

    var trailing: std.ArrayList([]const u8) = .empty;
    for (rows) |row| {
        if (row.label.len > 0 and row.label[row.label.len - 1] == ' ') try trailing.append(allocator, row.id);
    }

    var fragment_rows_out: std.ArrayList(FragmentIdentityRow) = .empty;
    for (rows) |row| {
        if (row.weapon_fragment) |element| {
            try fragment_rows_out.append(allocator, .{ .element = element, .id = row.id, .source_item_id = row.source_item_id });
        }
    }

    return .{
        .rows = rows,
        .counts = counts,
        .owners = owners,
        .duplicates = try duplicate_groups.toOwnedSlice(allocator),
        .trailing_space_ids = try trailing.toOwnedSlice(allocator),
        .fragment_rows = try fragment_rows_out.toOwnedSlice(allocator),
    };
}

/// The metadata rows' canonical form: every row minus `controller`, keys
/// sorted, compact separators (`export_common.canonical`).
fn canonicalMetadata(allocator: std.mem.Allocator, rows: []const Row) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.append(allocator, '[');
    for (rows, 0..) |row, i| {
        if (i != 0) try out.append(allocator, ',');
        try canonicalRow(allocator, &out, row);
    }
    try out.appendSlice(allocator, "]\n");
    return out.toOwnedSlice(allocator);
}

fn canonicalRow(allocator: std.mem.Allocator, out: *std.ArrayList(u8), row: Row) !void {
    try out.append(allocator, '{');
    try canonicalInt(allocator, out, "appraisal_tier", row.appraisal_tier);
    try out.append(allocator, ',');
    try canonicalBool(allocator, out, "battle_usable", row.battle_usable);
    try out.append(allocator, ',');
    try canonicalString(allocator, out, "category", row.category);
    try out.append(allocator, ',');
    try canonicalBool(allocator, out, "duplicate_label", row.duplicate_label);
    try out.append(allocator, ',');
    try canonicalOptString(allocator, out, "equipment_slot", row.equipment_slot);
    try out.append(allocator, ',');
    try canonicalInt(allocator, out, "equipment_type_mask", row.equipment_type_mask);
    try out.append(allocator, ',');
    try canonicalString(allocator, out, "id", row.id);
    try out.append(allocator, ',');
    try canonicalString(allocator, out, "label", row.label);
    try out.append(allocator, ',');
    try canonicalInt(allocator, out, "max_uses", row.max_uses);
    try out.append(allocator, ',');
    try canonicalString(allocator, out, "ownership", row.ownership);
    try out.append(allocator, ',');
    try canonicalInt(allocator, out, "price", row.price);
    try out.append(allocator, ',');
    try canonicalBool(allocator, out, "requires_target", row.requires_target);
    try out.append(allocator, ',');
    try canonicalInt(allocator, out, "source_item_id", row.source_item_id);
    try out.append(allocator, ',');
    try canonicalOperations(allocator, out, row.supported_operations);
    try out.append(allocator, ',');
    try canonicalBool(allocator, out, "usable", row.usable);
    try out.append(allocator, ',');
    try canonicalOptString(allocator, out, "weapon_fragment", row.weapon_fragment);
    try out.append(allocator, '}');
}

fn canonicalKey(allocator: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8) !void {
    try out.append(allocator, '"');
    try out.appendSlice(allocator, key);
    try out.appendSlice(allocator, "\":");
}

fn canonicalInt(allocator: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, value: anytype) !void {
    try canonicalKey(allocator, out, key);
    var buf: [24]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{d}", .{value}) catch unreachable;
    try out.appendSlice(allocator, text);
}

fn canonicalBool(allocator: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, value: bool) !void {
    try canonicalKey(allocator, out, key);
    try out.appendSlice(allocator, if (value) "true" else "false");
}

fn canonicalString(allocator: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, value: []const u8) !void {
    try canonicalKey(allocator, out, key);
    try canonicalQuoted(allocator, out, value);
}

fn canonicalOptString(allocator: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, value: ?[]const u8) !void {
    try canonicalKey(allocator, out, key);
    if (value) |string| {
        try canonicalQuoted(allocator, out, string);
    } else {
        try out.appendSlice(allocator, "null");
    }
}

fn canonicalOperations(allocator: std.mem.Allocator, out: *std.ArrayList(u8), supported: []const []const u8) !void {
    try out.appendSlice(allocator, "\"supported_operations\":[");
    for (supported, 0..) |operation, i| {
        if (i != 0) try out.append(allocator, ',');
        try canonicalQuoted(allocator, out, operation);
    }
    try out.appendSlice(allocator, "]");
}

fn canonicalQuoted(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: []const u8) !void {
    try out.append(allocator, '"');
    for (value) |c| {
        if (c < 0x20 or c >= 0x80) return identity.Error.NonAsciiString;
        switch (c) {
            '"' => try out.appendSlice(allocator, "\\\""),
            '\\' => try out.appendSlice(allocator, "\\\\"),
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            else => try out.append(allocator, c),
        }
    }
    try out.append(allocator, '"');
}

/// Compile the identity-hashed packet straight off the disc and the
/// reviewed admission file.
pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, admission_bytes: []const u8) ![]const u8 {
    const admission = try parseAdmission(allocator, admission_bytes);

    // MAIN.EXE must match the reviewed source fingerprints.
    const file = try items.mainFile(io, allocator, image);
    const body = try items.mainBody(io, allocator, image);
    const file_hex = identity.sha256Hex(file);
    const image_hex = identity.sha256Hex(body);
    if (!std.mem.eql(u8, &file_hex, admission.source.main_file_sha256) or
        !std.mem.eql(u8, &image_hex, admission.source.main_image_sha256))
    {
        return error.MainSourceMismatch;
    }

    const derived = try deriveRows(allocator, &admission, body);

    // The identity gate: the disc-derived metadata rows must hash to the
    // reviewed admission fingerprint.
    const metadata = try canonicalMetadata(allocator, derived.rows);
    const metadata_hex = identity.sha256Hex(metadata);
    if (!std.mem.eql(u8, &metadata_hex, admission.identity_metadata_sha256)) {
        return error.MetadataDigestMismatch;
    }

    var bound: usize = 0;
    for (derived.rows) |row| {
        if (row.controller_admitted) bound += 1;
    }
    const unbound = derived.rows.len - bound;

    const digest = try identityDigest(allocator, derived.rows, admission.engine_shared_capacity, admission.engine_operations, &derived.counts);

    const ControllerOut = struct {
        kind: ControllerKind,
        tag: ?[]const u8 = null,
        reason: ?UnboundReason = null,
    };
    const ItemOut = struct {
        id: []const u8,
        source_item_id: u16,
        label: []const u8,
        category: Category,
        ownership: Ownership,
        price: u32,
        max_uses: u8,
        usable: bool,
        requires_target: bool,
        battle_usable: bool,
        appraisal_tier: u8,
        equipment_slot: ?EquipmentSlot,
        equipment_type_mask: u8,
        weapon_fragment: ?Fragment,
        duplicate_label: bool,
        supported_operations: []const Operation,
        controller: ControllerOut,
    };
    const items_out = try allocator.alloc(ItemOut, derived.rows.len);
    for (derived.rows, items_out) |row, *dst| {
        dst.* = .{
            .id = row.id,
            .source_item_id = row.source_item_id,
            .label = row.label,
            .category = try enumOf(Category, row.category),
            .ownership = try enumOf(Ownership, row.ownership),
            .price = row.price,
            .max_uses = row.max_uses,
            .usable = row.usable,
            .requires_target = row.requires_target,
            .battle_usable = row.battle_usable,
            .appraisal_tier = row.appraisal_tier,
            .equipment_slot = if (row.equipment_slot) |slot| try enumOf(EquipmentSlot, slot) else null,
            .equipment_type_mask = row.equipment_type_mask,
            .weapon_fragment = if (row.weapon_fragment) |fragment| try enumOf(Fragment, fragment) else null,
            .duplicate_label = row.duplicate_label,
            .supported_operations = blk: {
                const converted = try allocator.alloc(Operation, row.supported_operations.len);
                for (row.supported_operations, converted) |operation, *op_dst| op_dst.* = try enumOf(Operation, operation);
                break :blk converted;
            },
            .controller = if (row.controller_admitted)
                .{ .kind = .items_enum, .tag = row.tag }
            else
                .{ .kind = .unbound, .reason = .no_items_enum_member },
        };
    }

    const CategoryOut = struct { id: Category, ownership: Ownership, count: u16 };
    var cat_out: [categories.len]CategoryOut = undefined;
    for (categories, 0..) |category, i| {
        cat_out[i] = .{ .id = try enumOf(Category, category), .ownership = try enumOf(Ownership, derived.owners[i]), .count = derived.counts[i] };
    }

    const appraisal_count = derived.counts[indexOf(&categories, "appraised_decoration").?];
    const detail = try std.fmt.allocPrint(allocator, "{d} reviewed source identities have no runtime items.Id representation; shared-ledger operations on them fail with a typed error. All {d} source appraisal identities retain complete unidentified state.", .{ unbound, appraisal_count });
    var blockers_out = try allocator.alloc(BlockerDoc, 1 + admission.blockers.len);
    blockers_out[0] = .{ .code = "controller_identity_unbound", .detail = detail };
    @memcpy(blockers_out[1..], admission.blockers);

    return zon.stringifyAlloc(allocator, .{
        .schema = schema_name,
        .source = .{
            .reviewed_packet_commit = admission.source.reviewed_packet_commit,
            .reviewed_packet_schema = admission.source.reviewed_packet_schema,
            .item_contracts_sha256 = admission.source.item_contracts_sha256,
            .reviewed_items_digest = admission.source.reviewed_items_digest,
            .main_file_sha256 = admission.source.main_file_sha256,
            .main_image_sha256 = admission.source.main_image_sha256,
            .identity_digest = digest,
        },
        .items = items_out,
        .categories = &cat_out,
        .engine = .{
            .shared_capacity = admission.engine.shared_capacity,
            .duplicate_acquisition = admission.engine.duplicate_acquisition,
            .append = admission.engine.append,
            .remove = admission.engine.remove,
            .query = admission.engine.query,
            .uses = admission.engine.uses,
            .transfer = admission.engine.transfer,
            .equipment_eligibility = admission.engine.equipment_eligibility,
            .source_operations = blk: {
                const converted = try allocator.alloc(struct { id: []const u8, effect: Effect, status: OperationStatus }, admission.engine.source_operations.len);
                for (admission.engine.source_operations, converted) |operation, *op_dst| op_dst.* = .{
                    .id = operation.id,
                    .effect = try enumOf(Effect, operation.effect),
                    .status = try enumOf(OperationStatus, operation.status),
                };
                break :blk converted;
            },
        },
        .bindings = .{
            .items_enum_bound = bound,
            .unbound = unbound,
            .runtime_tags = bound,
            .degraded_runtime_tags = .{},
            .unbound_treatment = "typed_failure_without_runtime_identity",
        },
        .blockers = blockers_out,
        .identities = .{
            .stable_id_policy = "lower_snake_case; duplicate labels get __source_<item id>",
            .duplicate_label_groups = derived.duplicates,
            .trailing_space_labels = derived.trailing_space_ids,
            .weapon_fragments = blk: {
                const converted = try allocator.alloc(struct { element: Fragment, id: []const u8, source_item_id: u16 }, derived.fragment_rows.len);
                for (derived.fragment_rows, converted) |row, *frag_dst| frag_dst.* = .{
                    .element = try enumOf(Fragment, row.element),
                    .id = row.id,
                    .source_item_id = row.source_item_id,
                };
                break :blk converted;
            },
        },
    });
}

test "fnv wire digest matches the version-1 vector" {
    const allocator = std.testing.allocator;
    // Vector generated by generate_item_ledger.py's identity_digest over
    // the identical one-row packet.
    const row = Row{
        .id = "medicine",
        .source_item_id = 25,
        .label = "Medicine",
        .category = "consumable",
        .ownership = "usable_bundle",
        .price = 100,
        .max_uses = 6,
        .usable = true,
        .requires_target = false,
        .battle_usable = true,
        .appraisal_tier = 0,
        .equipment_slot = null,
        .equipment_type_mask = 0,
        .weapon_fragment = null,
        .duplicate_label = false,
        .supported_operations = &operations,
        .controller_admitted = true,
        .tag = "medicine",
    };
    const wire_operations = [_]WireOperation{
        .{ .effect = "shared_acquire", .status = "bound" },
        .{ .effect = "shared_remove", .status = "bound" },
        .{ .effect = "deposit_identified", .status = "bound_to_storage_owner" },
    };
    var counts: [categories.len]u16 = @splat(0);
    counts[indexOf(&categories, "consumable").?] = 1;
    const digest = try identityDigest(allocator, &.{row}, 7, &wire_operations, &counts);
    defer allocator.free(digest);
    try std.testing.expectEqualStrings("618bcb52d3c8e26c", digest);
}

pub const AdmissionReport = struct {
    admitted_count: usize,
    enum_tag_count: usize,
    ledger_sha256: [64]u8,
    admission_sha256: [64]u8,
    identity_digest: []const u8,
};

fn parseItemsEnumTags(allocator: std.mem.Allocator, items_zig_bytes: []const u8) ![]const []const u8 {
    const start_marker = "pub const Id = enum";
    const start = std.mem.indexOf(u8, items_zig_bytes, start_marker) orelse return error.InvalidItemsEnum;
    const open_brace = std.mem.indexOfPos(u8, items_zig_bytes, start, "{") orelse return error.InvalidItemsEnum;
    const after_open = open_brace + 1;
    const stop = std.mem.indexOfPos(u8, items_zig_bytes, after_open, "pub fn") orelse
        std.mem.indexOfPos(u8, items_zig_bytes, after_open, "};") orelse
        return error.InvalidItemsEnum;
    const body = items_zig_bytes[after_open..stop];

    var tags: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |raw_line| {
        const no_comment = if (std.mem.indexOf(u8, raw_line, "//")) |idx| raw_line[0..idx] else raw_line;
        const trimmed = std.mem.trim(u8, no_comment, " \t\r,");
        if (trimmed.len == 0 or std.mem.eql(u8, trimmed, "};")) continue;
        try tags.append(allocator, trimmed);
    }
    return tags.toOwnedSlice(allocator);
}

/// Verify curated admission, `items.zig` enum ordering, `menu_lists.json` capacities,
/// and `item_progression.json` ledger digest against the natively compiled ledger.
pub fn verifyAdmissionCoverage(
    allocator: std.mem.Allocator,
    ledger_bytes: []const u8,
    admission_bytes: []const u8,
    items_zig_bytes: []const u8,
    menu_lists_bytes: []const u8,
    item_progression_bytes: []const u8,
) !AdmissionReport {
    const LedgerDoc = struct {
        source: struct {
            identity_digest: []const u8,
        },
        items: []const struct {
            id: []const u8,
            source_item_id: u16,
        },
    };
    const AdmissionDoc = struct {
        schema: []const u8,
        runtime_source_ids: []const u16,
    };
    const MenuListsDoc = struct {
        capacities: struct {
            admitted_items: usize,
            source_item_records: usize,
        },
    };
    const ProgressionDoc = struct {
        item_source: struct {
            sha256: []const u8,
        },
    };

    const parsed_ledger = try zon.parseFromSliceLeaky(LedgerDoc, allocator, ledger_bytes, .{ .ignore_unknown_fields = true });
    const parsed_admission = try std.json.parseFromSliceLeaky(AdmissionDoc, allocator, admission_bytes, .{ .ignore_unknown_fields = true });
    const parsed_menu = try std.json.parseFromSliceLeaky(MenuListsDoc, allocator, menu_lists_bytes, .{ .ignore_unknown_fields = true });
    const parsed_prog = try std.json.parseFromSliceLeaky(ProgressionDoc, allocator, item_progression_bytes, .{ .ignore_unknown_fields = true });

    if (parsed_ledger.items.len != parsed_admission.runtime_source_ids.len) return error.InvalidRuntimeAdmission;
    var by_source_id = std.AutoHashMap(u16, []const u8).init(allocator);
    defer by_source_id.deinit();
    for (parsed_ledger.items) |row| {
        const gop = try by_source_id.getOrPut(row.source_item_id);
        if (gop.found_existing) return error.InvalidRuntimeAdmission;
        gop.value_ptr.* = row.id;
    }

    const enum_tags = try parseItemsEnumTags(allocator, items_zig_bytes);
    if (enum_tags.len != parsed_admission.runtime_source_ids.len) return error.ItemEnumOrderMismatch;

    var seen = std.AutoHashMap(u16, void).init(allocator);
    defer seen.deinit();
    for (parsed_admission.runtime_source_ids, enum_tags) |adm_id, tag| {
        const gop = try seen.getOrPut(adm_id);
        if (gop.found_existing) return error.InvalidRuntimeAdmission;
        const ledger_id = by_source_id.get(adm_id) orelse return error.InvalidRuntimeAdmission;
        if (!std.mem.eql(u8, tag, ledger_id)) return error.ItemEnumOrderMismatch;
    }

    if (parsed_menu.capacities.admitted_items != parsed_ledger.items.len or parsed_menu.capacities.source_item_records != 179) {
        return error.MenuCapacityMismatch;
    }

    const ledger_sha = identity.sha256Hex(ledger_bytes);
    if (!std.mem.eql(u8, parsed_prog.item_source.sha256, &ledger_sha)) {
        return error.ProgressionHashMismatch;
    }

    return .{
        .admitted_count = parsed_ledger.items.len,
        .enum_tag_count = enum_tags.len,
        .ledger_sha256 = ledger_sha,
        .admission_sha256 = identity.sha256Hex(admission_bytes),
        .identity_digest = parsed_ledger.source.identity_digest,
    };
}

pub fn emitVerificationZon(allocator: std.mem.Allocator, report: AdmissionReport) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-item-ledger-verification/1",
        .admitted_count = report.admitted_count,
        .enum_tag_count = report.enum_tag_count,
        .ledger_sha256 = try allocator.dupe(u8, &report.ledger_sha256),
        .admission_sha256 = try allocator.dupe(u8, &report.admission_sha256),
        .identity_digest = report.identity_digest,
    });
}

test "parseItemsEnumTags preserves declaration order" {
    const sample =
        \\pub const Id = enum(u8) {
        \\    bandanna,
        \\    headband,
        \\    pub fn sourceId(self: Id) u16 {
        \\        return @intFromEnum(self);
        \\    }
        \\};
    ;
    const tags = try parseItemsEnumTags(std.testing.allocator, sample);
    defer std.testing.allocator.free(tags);
    try std.testing.expectEqual(@as(usize, 2), tags.len);
    try std.testing.expectEqualStrings("bandanna", tags[0]);
    try std.testing.expectEqualStrings("headband", tags[1]);
}

test "category and ownership indexes are one-based in the tables" {
    try std.testing.expectEqual(@as(usize, 1), indexOf(&categories, "equipment_body").?);
    try std.testing.expectEqual(@as(usize, 3), ownershipIndex("weapon_attachment").?);
    try std.testing.expectEqual(@as(?usize, null), ownershipIndex("unknown"));
}
