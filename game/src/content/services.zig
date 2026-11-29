//! Typed shop, inn and field service parameter definitions (C8).
//!
//! Covers VB6 inn (`suikoden-inn/1`) and shop (`suikoden-items/7`) rules plus
//! disc-wide service parameters extracted from area overlay `0x43` callers.
const std = @import("std");

pub const ServiceKind = enum {
    shop,
    blacksmith,
    rune_master,
    appraisal,
    inn,
};

pub const AreaShop = struct {
    area_file: []const u8,
    room: u8,
    entity: u8,
    arg_index: u8,
    stock_source_ids: []const u8,
    stock_names: []const []const u8,
    greeting: ?[]const u8,
};

pub const AreaBlacksmith = struct {
    area_file: []const u8,
    room: u8,
    entity: u8,
    arg_index: u8,
    level_limit: u8,
    greeting: ?[]const u8,
};

pub const AreaInn = struct {
    area_file: []const u8,
    room: u8,
    entity: u8,
    arg_index: u8,
    price_per_member: u16,
    insufficient_funds: ?[]const u8,
};

pub const AreaServiceCaller = struct {
    area_file: []const u8,
    room: u8,
    entity: u8,
    kind: ServiceKind,
    selector: u8,
    arg_index: u8,
};

pub const ServiceCatalog = struct {
    pub const schema_id = "suikoden-disc-services/1";

    schema: []const u8 = schema_id,
    appraisal_fee: u32,
    shops: []const AreaShop,
    blacksmiths: []const AreaBlacksmith,
    inns: []const AreaInn,
    other_callers: []const AreaServiceCaller,

    pub fn validate(self: ServiceCatalog) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedServiceCatalogSchema;
        if (self.appraisal_fee == 0) return error.InvalidAppraisalFee;
        for (self.shops) |sh| {
            if (sh.stock_source_ids.len == 0 or sh.stock_source_ids.len != sh.stock_names.len) return error.InvalidShopStock;
            for (sh.stock_source_ids) |id| {
                if (id == 0 or id > 179) return error.InvalidShopStockItem;
            }
        }
        for (self.blacksmiths) |bs| {
            if (bs.level_limit == 0 or bs.level_limit > 16) return error.InvalidBlacksmithLimit;
        }
        for (self.inns) |inn| {
            if (inn.price_per_member == 0) return error.InvalidInnRate;
        }
    }
};
