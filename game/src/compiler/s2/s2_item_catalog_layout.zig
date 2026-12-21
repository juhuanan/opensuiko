//! Physical catalogs shared by native item programs. Each embedded bank starts
//! relative to the caller’s catalog base, not the start of the executable.
pub const Table = struct { path: []const u8, stride: usize, offset: usize };
pub const tables = [_]Table{
    .{ .path = "CDROM/280_GAME/DOGU.BIN", .stride = 64, .offset = 0 },
    .{ .path = "CDROM/280_GAME/BOGU.BIN", .stride = 76, .offset = 0x1700 },
    .{ .path = "CDROM/280_GAME/EMBL.BIN", .stride = 62, .offset = 0x55ac },
    .{ .path = "CDROM/280_GAME/FOOD.BIN", .stride = 56, .offset = 0x52d4 },
    .{ .path = "CDROM/280_GAME/TRADE.BIN", .stride = 56, .offset = 0x362c },
    .{ .path = "CDROM/280_GAME/EX_ITEM.BIN", .stride = 56, .offset = 0x418c },
    .{ .path = "CDROM/280_GAME/DISH.BIN", .stride = 64, .offset = 0x70cc },
};
