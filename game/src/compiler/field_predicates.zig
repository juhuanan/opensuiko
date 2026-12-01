//! Typed field predicate and selection decoding.
const std = @import("std");
const field_ast = @import("field_ast.zig");
const pad_direction_masks = [4]u16{ 0x1000, 0x2000, 0x4000, 0x8000 };
pub const Term = field_ast.Term;
pub const TermKind = @FieldType(Term, "kind");
pub const TermCoordinate = @typeInfo(@FieldType(Term, "coordinate")).optional.child;
pub const CoordinateAxis = @FieldType(TermCoordinate, "axis");
pub const Predicate = struct {
    present: bool,
    terms: []Term,
    end: usize = 0,
};

pub fn storyFlagTyped(allocator: std.mem.Allocator, index: u8, mask: u8) !field_ast.Flag {
    return .{ .id = try std.fmt.allocPrint(allocator, "scenario_{d:0>4}", .{index}), .mask = mask };
}

/// The population/event predicate subset used by the qualified rooms.
pub fn decodePredicate(allocator: std.mem.Allocator, data: []const u8, offset: ?usize) !Predicate {
    return decodePredicateProjected(allocator, data, offset, false);
}

pub fn decodePredicateProjected(allocator: std.mem.Allocator, data: []const u8, offset: ?usize, counter: bool) !Predicate {
    if (offset == null) return .{ .present = false, .terms = &.{} };
    var terms: std.ArrayList(Term) = .empty;
    errdefer terms.deinit(allocator);
    var cursor = offset.?;
    for (0..64) |_| {
        if (cursor >= data.len) return error.SourceShort;
        const opcode = data[cursor];
        cursor += 1;
        if (opcode == 0x06) return .{ .present = true, .terms = try terms.toOwnedSlice(allocator), .end = cursor };
        if (opcode == 0x00) continue;
        const count: usize = switch (opcode) {
            0x03 => 0,
            0x04, 0x05 => 0,
            0x01, 0x02, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x13, 0x14 => 2,
            0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x15, 0x16, 0x17, 0x18, 0x19 => 1,
            else => return error.UnsupportedPredicate,
        };
        if (opcode == 0x04) {
            if (cursor >= data.len) return error.SourceShort;
            const index = data[cursor];
            cursor += 1;
            if (index >= pad_direction_masks.len) return error.UnsupportedPredicate;
            var term: Term = .{ .kind = .pressed_mask };
            term.index = index;
            term.mask = pad_direction_masks[index];
            try terms.append(allocator, term);
            continue;
        }
        if (cursor + count > data.len) return error.SourceShort;
        const args = data[cursor .. cursor + count];
        cursor += count;
        // The legacy counter projection omits source confirm and random
        // terms only for the qualified coordinate-triggered forms.
        if (counter and (opcode == 3 or opcode == 0x15)) continue;
        var term: Term = undefined;
        switch (opcode) {
            0x05 => term = .{ .kind = .interaction },
            0x07, 0x08 => term = .{ .kind = if (opcode == 0x07) .story_mask_set else .story_mask_clear, .flag = try storyFlagTyped(allocator, args[0], args[1]) },
            0x01, 0x02, 0x0B, 0x0C => {
                const strict = opcode <= 2;
                if (strict and @as(u16, args[0]) + 1 >= args[1]) return error.UnsupportedPredicate;
                term = .{ .kind = .coordinate_range };
                term.coordinate = .{
                    .axis = if (opcode == 0x0B or opcode == 1) .x else .y,
                    .first = args[0] + @intFromBool(strict),
                    .last = args[1] - @intFromBool(strict),
                };
            },
            0x09, 0x0A => term = .{ .kind = if (opcode == 0x09) .room_mask_set else .room_mask_clear },
            0x0D => term = .{ .kind = .money_at_least },
            0x0E, 0x0F => term = .{ .kind = if (opcode == 0x0E) .party_contains else .party_excludes },
            0x10, 0x11, 0x19 => term = .{ .kind = if (opcode == 0x10) .recruit_present else if (opcode == 0x11) .recruit_absent else .recruit_ever },
            0x12 => term = .{ .kind = .party_count_equals },
            0x13 => term = .{ .kind = .level_at_least },
            0x14 => term = .{ .kind = .stage_at_least },
            0x15 => term = .{ .kind = .random_chance },
            0x16 => term = .{ .kind = .recruit_count_at_least },
            0x17, 0x18 => term = .{ .kind = .has_item },
            else => return error.UnsupportedPredicate,
        }
        switch (opcode) {
            0x09, 0x0A => {
                term.index = args[0];
                term.mask = args[1];
            },
            0x0D => term.amount = @as(u32, args[0]) * 100,
            0x0E, 0x0F => term.character_id = args[0],
            0x10, 0x11, 0x19 => term.slot = args[0],
            0x12 => term.count = args[0],
            0x13 => {
                term.character_id = args[0];
                term.level = args[1];
            },
            0x14 => term.stage = args[1],
            0x15 => term.divisor = args[0] + 1,
            0x16 => term.count = args[0],
            0x17, 0x18 => {
                term.item_id = args[0];
                term.require_key = opcode == 0x18;
            },
            else => {},
        }
        try terms.append(allocator, term);
    }
    return error.UnsupportedPredicate;
}

pub const CoordinateRange = struct { first: i64, last: i64 };

pub fn predicateRange(terms: []const Term, axis: []const u8) ?CoordinateRange {
    for (terms) |term| {
        if (term.kind != .coordinate_range) continue;
        const coordinate = term.coordinate orelse continue;
        if (!std.mem.eql(u8, @tagName(coordinate.axis), axis)) continue;
        return .{ .first = coordinate.first, .last = coordinate.last };
    }
    return null;
}

pub fn selectionRange(terms: []const field_ast.Selection, kind: @FieldType(field_ast.Selection, "kind")) ?CoordinateRange {
    for (terms) |term| {
        if (term.kind != kind) continue;
        return .{ .first = term.min, .last = term.max };
    }
    return null;
}

pub fn conditionTerms(allocator: std.mem.Allocator, event: Predicate) ![]Term {
    var conditions: std.ArrayList(Term) = .empty;
    errdefer conditions.deinit(allocator);
    for (event.terms) |term| {
        if (term.kind == .story_mask_set or term.kind == .story_mask_clear) try conditions.append(allocator, term);
    }
    return conditions.toOwnedSlice(allocator);
}

/// `resolve_selection_and_conditions` + `event_selection_term`: coordinate
/// ranges precede the remaining selection terms, while story terms become
/// program conditions and never appear in the runtime selection list.
pub fn selectionTerms(allocator: std.mem.Allocator, event: Predicate) ![]field_ast.Selection {
    return selectionTermsProjected(allocator, event, false);
}

pub fn selectionTermsProjected(allocator: std.mem.Allocator, event: Predicate, party_proxy: bool) ![]field_ast.Selection {
    var selection: std.ArrayList(field_ast.Selection) = .empty;
    errdefer selection.deinit(allocator);
    for (event.terms) |term| {
        if (term.kind != .coordinate_range) continue;
        const coordinate = term.coordinate orelse return error.UnsupportedPredicate;
        try selection.append(allocator, .{
            .kind = if (coordinate.axis == .x) .hero_x_inclusive else .hero_y_inclusive,
            .min = coordinate.first,
            .max = coordinate.last,
        });
    }
    if (party_proxy) for (event.terms) |term| {
        if (term.kind != .party_excludes) continue;
        try selection.append(allocator, .{ .kind = .party_absent, .index = term.character_id orelse return error.UnsupportedPredicate });
    };
    for (event.terms) |term| {
        if (term.kind == .coordinate_range or term.kind == .story_mask_set or term.kind == .story_mask_clear or
            term.kind == .interaction or (party_proxy and term.kind == .party_excludes)) continue;
        var selected: field_ast.Selection = .{ .kind = undefined };
        selected.kind = switch (term.kind) {
            .pressed_mask => .pressed_mask,
            .party_contains => .party_contains,
            .party_count_equals => .party_count_equals,
            .recruit_count_at_least => .recruit_count_at_least,
            .recruit_present => .recruit_present,
            .recruit_absent => .recruit_absent,
            .recruit_ever => .recruit_ever,
            .has_item => .has_item,
            .level_at_least => .level_at_least,
            .stage_at_least => .stage_at_least,
            .random_chance => .random_chance,
            .room_mask_set => .room_mask_set,
            .room_mask_clear => .room_mask_clear,
            .money_at_least => .money_at_least,
            else => return error.UnsupportedPredicate,
        };
        switch (term.kind) {
            .pressed_mask => selected.mask = term.mask orelse return error.UnsupportedPredicate,
            .party_contains => selected.index = term.character_id orelse return error.UnsupportedPredicate,
            .party_count_equals, .recruit_count_at_least => selected.index = @intCast(term.count orelse return error.UnsupportedPredicate),
            .recruit_present, .recruit_absent, .recruit_ever => selected.index = term.slot orelse return error.UnsupportedPredicate,
            .has_item => {
                selected.index = @intCast(term.item_id orelse return error.UnsupportedPredicate);
                selected.require_key = term.require_key;
            },
            .level_at_least => {
                selected.index = term.character_id orelse return error.UnsupportedPredicate;
                selected.min = term.level orelse return error.UnsupportedPredicate;
            },
            .stage_at_least => selected.min = term.stage orelse return error.UnsupportedPredicate,
            .random_chance => selected.divisor = term.divisor orelse return error.UnsupportedPredicate,
            .room_mask_set, .room_mask_clear => {
                selected.index = term.index orelse return error.UnsupportedPredicate;
                selected.mask = term.mask orelse return error.UnsupportedPredicate;
            },
            .money_at_least => selected.amount = term.amount orelse return error.UnsupportedPredicate,
            else => unreachable,
        }
        try selection.append(allocator, selected);
    }
    return selection.toOwnedSlice(allocator);
}

pub fn recordStoryFlag(flag: field_ast.Flag, indices: *[256]bool) !void {
    if (!std.mem.startsWith(u8, flag.id, "scenario_")) return error.UnsupportedPredicate;
    const index = try std.fmt.parseInt(u8, flag.id["scenario_".len..], 10);
    indices[index] = true;
}

pub fn recordStoryIndices(terms: []const Term, indices: *[256]bool) !void {
    for (terms) |term| {
        if (term.kind != .story_mask_set and term.kind != .story_mask_clear) continue;
        try recordStoryFlag(term.flag orelse return error.UnsupportedPredicate, indices);
    }
}

pub fn hasInteraction(terms: []const Term) bool {
    for (terms) |term| if (term.kind == .interaction) return true;
    return false;
}

pub fn extendedPopulation(classification: Predicate, event: Predicate) bool {
    for ([_][]const Term{ classification.terms, event.terms }) |terms| {
        for (terms) |term| {
            if (term.kind != .story_mask_set and term.kind != .story_mask_clear and
                term.kind != .unsupported and term.kind != .interaction and
                term.kind != .coordinate_range) return true;
        }
    }
    return false;
}
