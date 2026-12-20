//! Suikoden II field services: Trading Post rotation, HQ/town shop shelves,
//! blacksmith caps, inn rest, tablet, teleport spawn lookup, level scaling,
//! minigame launch, and formation draw staging.
const std = @import("std");
const field = @import("field");
const pause = @import("pause_menu");
const s2_event_runtime = @import("s2_event_runtime");
const journey = @import("journey.zig");
const modes = @import("modes.zig");

fn findS2MerchantResource(state: *const journey.State, svc: s2_event_runtime.ServiceRequest) ?*const journey.s2_merchants.Resource {
    const packet = state.s2_merchants orelse return null;
    for (packet.areas) |*a| {
        if (a.region == svc.region and a.area == svc.area) {
            if (a.find(svc.scene, svc.event, svc.pc)) |site| return a.record(site);
        }
    }
    return null;
}

pub fn applyS2LevelScale(state: *journey.State, scale: s2_event_runtime.PendingLevelScale) void {
    const ref_id = s2_event_runtime.profileId(scale.ref_cid) orelse return;
    const target_id = s2_event_runtime.profileId(scale.target_cid) orelse return;
    var ref_lvl: ?u8 = null;
    for (0..state.combat.partyCount()) |i| {
        if (std.mem.eql(u8, state.combat.progress.party.at(i).id, ref_id)) {
            ref_lvl = state.combat.characterAt(i).level;
            break;
        }
    }
    if (ref_lvl == null) {
        for (state.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            if (std.mem.eql(u8, state.combat.progress.party.backing()[slot].id, ref_id)) {
                ref_lvl = state.combat.characters[slot].level;
                break;
            }
        }
    }
    const base = ref_lvl orelse return;
    const desired: u8 = if (scale.subtract)
        @max(@as(u8, 1), base -| scale.delta)
    else
        @min(@as(u8, 99), base +| scale.delta);
    var changed = false;
    for (0..state.combat.partyCount()) |i| {
        const m = state.combat.progress.party.at(i);
        const ch = state.combat.characterMut(i);
        if (std.mem.eql(u8, m.id, target_id) and ch.level < desired) {
            const diff: u16 = desired - ch.level;
            ch.level = desired;
            m.max_hp +|= diff * 12;
            m.hp = m.max_hp;
            changed = true;
            break;
        }
    }
    if (!changed) {
        for (state.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            const m = &state.combat.progress.party.backing()[slot];
            const ch = &state.combat.characters[slot];
            if (std.mem.eql(u8, m.id, target_id) and ch.level < desired) {
                const diff: u16 = desired - ch.level;
                ch.level = desired;
                m.max_hp +|= diff * 12;
                m.hp = m.max_hp;
                changed = true;
                break;
            }
        }
    }
    if (changed) state.syncProgressToField();
}

pub fn handleS2Service(state: *journey.State, svc: s2_event_runtime.ServiceRequest) pause.Effect {
    const resource = findS2MerchantResource(state, svc);
    switch (svc.kind) {
        .inn => {
            const rate: u16 = if (resource) |r| r.potch_per_member orelse svc.price_per_member else svc.price_per_member;
            const cost: u32 = @as(u32, rate) * @as(u32, @intCast(state.field_state.progress.party.len));
            if (cost > 0 and state.field_state.progress.money < cost) {
                state.menu.notify("Not enough potch.");
                return .none;
            }
            state.field_state.progress.money -= cost;
            for (0..state.field_state.progress.party.len) |i| {
                const member = state.field_state.progress.party.at(i);
                member.hp = member.max_hp;
                member.rune_charges = member.max_rune_charges;
                member.status = .healthy;
            }
            state.field_state.rest_ticks = 60;
            state.syncProgressFromField();
            return .none;
        },
        .item_shop, .armor_shop, .hq_shop, .trading_post, .blacksmith, .rune_master, .appraisal, .warehouse, .save_point, .bathhouse, .library, .window_styles, .sound_themes, .music_player => {
            const use_s2_rune_shop = svc.kind == .rune_master and state.s2_item_catalogue != null;
            const facility: field.game_state.event_runtime.FieldService = switch (svc.kind) {
                .item_shop, .armor_shop, .hq_shop, .trading_post => .shop,
                .blacksmith => .blacksmith,
                .rune_master => if (use_s2_rune_shop) .shop else .rune_master,
                .appraisal => .appraisal,
                .warehouse => .storage,
                .save_point => .save_point,
                .bathhouse => .bathhouse,
                .library => .library,
                .window_styles => .window_styles,
                .sound_themes => .sound_themes,
                .music_player => .music_player,
                else => unreachable,
            };
            state.menu.s2_shop_len = 0;
            state.menu.s2_trading_post = svc.kind == .trading_post;
            state.menu.s2_trade_region = svc.region;
            state.menu.s2_trade_area = svc.area;
            state.menu.s2_shop_title = switch (svc.kind) {
                .armor_shop => "Armor Shop",
                .hq_shop => "HQ Item & Armor Shop",
                .trading_post => "Trading Post",
                .rune_master => if (svc.id == 35) "HQ Rune Shop" else "Rune Shop",
                else => "Item Shop",
            };
            if (svc.kind == .item_shop or svc.kind == .armor_shop or svc.kind == .hq_shop or svc.kind == .trading_post or use_s2_rune_shop) {
                if (state.s2_item_catalogue) |cat| {
                    if (svc.kind == .trading_post) {
                        const rows = cat.banks[4].rows;
                        var priced_count: usize = 0;
                        for (rows) |row| {
                            if (row.label == .named and row.base_potch > 0) priced_count += 1;
                        }
                        if (priced_count > 0) {
                            const start = (@as(usize, svc.region) * 5 + svc.area) % priced_count;
                            var seen: usize = 0;
                            for (0..2) |_| {
                                for (rows) |row| {
                                    if (row.label != .named or row.base_potch == 0) continue;
                                    if (seen >= start and state.menu.s2_shop_len < 10 and state.menu.s2_shop_len < state.menu.s2_shop_buf.len) {
                                        state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                            .category = 4,
                                            .index = row.index,
                                            .name = row.name.?,
                                            .price = pause.State.s2TradePrice(row.base_potch, svc.region, svc.area, row.index),
                                        };
                                        state.menu.s2_shop_len += 1;
                                    }
                                    seen += 1;
                                }
                            }
                        }
                    } else if (svc.kind == .hq_shop) {
                        for ([2]u8{ 0, 1 }) |cat_idx| {
                            var added: usize = 0;
                            for (cat.banks[cat_idx].rows) |row| {
                                if (row.label != .named or row.base_potch == 0) continue;
                                if (added >= 6 or state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                    .category = cat_idx,
                                    .index = row.index,
                                    .name = row.name.?,
                                    .price = row.base_potch,
                                };
                                state.menu.s2_shop_len += 1;
                                added += 1;
                            }
                        }
                    } else {
                        if (resource) |r| if (r.shelf) |shelf| {
                            for (shelf.primary) |key| {
                                if (state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                if (cat.named(key.category, key.index)) |row| {
                                    state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                        .category = key.category,
                                        .index = key.index,
                                        .name = row.name.?,
                                        .price = row.base_potch,
                                    };
                                    state.menu.s2_shop_len += 1;
                                }
                            }
                        };
                        if (state.menu.s2_shop_len == 0) {
                            const cat_idx: u8 = switch (svc.kind) {
                                .armor_shop => 1,
                                .rune_master => 2,
                                else => 0,
                            };
                            for (cat.banks[cat_idx].rows) |row| {
                                if (row.label != .named or row.base_potch == 0) continue;
                                if (state.menu.s2_shop_len >= 6 or state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                    .category = cat_idx,
                                    .index = row.index,
                                    .name = row.name.?,
                                    .price = row.base_potch,
                                };
                                state.menu.s2_shop_len += 1;
                            }
                        }
                    }
                }
                state.menu.stock_slot = 0;
            }
            const service_id: u8 = if (svc.kind == .blacksmith)
                if (svc.id == 37) @as(u8, 16) else if (resource) |r| @max(@as(u8, 1), @min(@as(u8, 16), r.index +| 5)) else @as(u8, 16)
            else
                @truncate(svc.id);
            state.field_state.pending_service = .{ .kind = facility, .id = service_id };
            const effect = state.menu.tickWithArrival(state.package, &state.field_state, .{}, .immediate);
            state.syncProgressFromField();
            return effect;
        },
        .tablet => {
            var flags: [108]u8 = @splat(0);
            if (state.s2_vm) |*vm| {
                flags = vm.tabletFlags();
            } else if (state.field_state.progress.story.scenario) |story| {
                flags = story.recruit_flags;
            }
            flags[8] |= 1;
            state.menu.tablet_view = pause.tablet.loadView(flags);
            state.menu.field_facility = .tablet;
            state.menu.phase = .tablet;
            return .none;
        },
        .party_change => {
            state.menu.phase = .formation;
            state.menu.member = 0;
            state.menu.slot = 0;
            return .none;
        },
        .teleport => {
            if (journey.S2TeleportMenu.open(state.package)) |menu| {
                state.s2_teleport = menu;
            } else {
                state.menu.notify("Viki has nowhere to teleport right now.");
            }
            return .none;
        },
        .ending => {
            modes.startEnding(state, std.heap.page_allocator) catch {
                state.menu.notify("The ending sequence is unavailable.");
            };
            return .none;
        },
        .dice, .cook_off, .dance, .fishing, .whack_a_mole, .rope_climb, .richmond_detective => {
            const kind: journey.s2_minigames.Kind = switch (svc.kind) {
                .dice => .chinchirorin,
                .cook_off => .cook_off,
                .dance => .dance,
                .fishing => .fishing,
                .whack_a_mole => .whack_a_mole,
                .rope_climb => .rope_climb,
                .richmond_detective => .richmond_detective,
                else => unreachable,
            };
            const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)) ^ @as(u32, svc.id));
            state.s2_minigame = journey.s2_minigames.Session.init(kind, @truncate(svc.id), seed);
            return .none;
        },
    }
}

pub fn resolveS2TeleportSpawn(state: *const journey.State, room_id: []const u8, room: field.Room) field.Point {
    if (state.s2_vm) |vm| {
        if (vm.packet.findRoom(room_id)) |ev_room| {
            for (vm.packet.areas) |area| {
                if (area.region == ev_room.region and area.area == ev_room.area) {
                    const wanted: field.Point = .{ .x = @as(i32, area.default_x) * 8, .y = @as(i32, area.default_y) * 8 };
                    if (room.contains(wanted.x, wanted.y) and room.canStand(wanted.x, wanted.y)) return wanted;
                    break;
                }
            }
        }
    }
    const cx: i32 = @divTrunc(room.width, 2);
    const cy: i32 = @divTrunc(room.height, 2);
    var radius: i32 = 0;
    while (radius < 32) : (radius += 1) {
        var dy: i32 = -radius;
        while (dy <= radius) : (dy += 1) {
            var dx: i32 = -radius;
            while (dx <= radius) : (dx += 1) {
                const px = cx + dx * 8;
                const py = cy + dy * 8;
                if (room.contains(px, py) and room.canStand(px, py)) return .{ .x = px, .y = py };
            }
        }
    }
    var py: i32 = 0;
    while (py < room.height) : (py += 8) {
        var px: i32 = 0;
        while (px < room.width) : (px += 8) {
            if (room.canStand(px, py)) return .{ .x = px, .y = py };
        }
    }
    return .{ .x = 0, .y = 0 };
}

/// A compiled S2 formation is not a runnable shared battle. Keep its field
/// fiber and save blocked until a future owner really enters and completes it.
/// Never apply a global trial's ordinal, ID-only name, or S1 random here.
pub fn resolveS2Request(state: *journey.State, vm: *const s2_event_runtime.State, request: *s2_event_runtime.PendingBattle, frame: anytype) !void {
    const site = request.site;
    if (frame.s2_formation_draw) |diagnostic| {
        if (diagnostic.vm != vm or !std.meta.eql(site, diagnostic.site)) return error.StaleS2BattleDraw;
    }
    if (request.result == .held_ordinal or request.result == .selected_source) return;
    const before = std.meta.activeTag(request.result);
    defer if (before != std.meta.activeTag(request.result))
        std.log.warn("S2 field {d}/{d}/{d} event {d} PC {d}: selector {d} held ({s})", .{ site.region, site.area, site.scene, site.event, site.pc, site.selector, @tagName(request.result) });
    if (!site.ordinary()) {
        request.result = .other_route;
        return;
    }
    const source = state.combat.content.s2_ordinary_formations orelse {
        request.result = .missing_catalog;
        return;
    };
    const bound = source.findDiagnostic(site.region, site.area, site.selector) orelse {
        request.result = .unknown_selector;
        return;
    };
    const diagnostic = frame.s2_formation_draw orelse {
        request.result = if (bound.encounter.ordinals != null) .incomplete_selector else .{ .needs_native_draw = bound.encounter.source_offset };
        return;
    };
    const stream = diagnostic.cursor;
    if (!stream.valid() or stream.bios_state == null) return error.UnboundS2NativeRandom;
    var proposed = try state.s2_random.diagnostic(vm, vm.room_visit, stream);
    const ordinal = try bound.encounter.ordinalForDraw(try proposed.next());
    const pick: s2_event_runtime.PendingBattle.Pick = .{ .descriptor = bound.encounter.source_offset, .ordinal = ordinal, .formation = null };
    const result: @TypeOf(request.result) = if (bound.encounter.at(ordinal)) |v| blk: {
        var chosen = pick;
        chosen.formation = v.source_offset;
        break :blk .{ .selected_source = chosen };
    } else |err| switch (err) {
        error.UnboundS2SelectedVariant => blk: {
            var held = pick;
            held.formation = bound.encounter.ordinals.?[ordinal - 1].held.source_offset;
            break :blk .{ .held_ordinal = held };
        },
        else => return err,
    };
    // Publish the draw exactly once, including an originally weighted hold.
    try state.s2_random.commit(vm, vm.room_visit, &proposed);
    request.result = result;
}
