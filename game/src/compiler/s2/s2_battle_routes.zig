//! Special battle selectors are NOT ordinary area formation indices. Read
//! executable descriptor references and match both their ISO size and LBA;
//! filenames or directory order are not evidence for a selector.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const zon = @import("compiler_shared").zon_fmt;

pub const Route = struct {
    selector: u8,
    program_path: []const u8,
    previously_loaded: bool = false,
};
pub const Routes = struct { wars: [17]Route, duels: [7]Route };

const Reader = struct {
    exe: []const u8,
    load: u32,

    fn init(exe: []const u8) !Reader {
        if (exe.len < 2048 or !std.mem.eql(u8, exe[0..8], "PS-X EXE")) return error.InvalidBattleDispatch;
        return .{ .exe = exe, .load = std.mem.readInt(u32, exe[24..28], .little) };
    }
    fn word(self: Reader, address: u32) !u32 {
        if (address < self.load or address & 3 != 0) return error.InvalidBattleDispatch;
        const offset: usize = 2048 + @as(usize, address - self.load);
        if (offset > self.exe.len or self.exe.len - offset < 4) return error.InvalidBattleDispatch;
        return std.mem.readInt(u32, self.exe[offset..][0..4], .little);
    }
    fn resolveEntry(self: Reader, table: u32, selector: u8, entries: []const catalog.CatalogEntry, prefix: []const u8) !catalog.CatalogEntry {
        const desc = try self.word(table + 4 * @as(u32, selector));
        const size = try self.word(desc);
        const lba = try self.word(std.math.add(u32, desc, 4) catch return error.InvalidBattleDispatch);
        var file: ?catalog.CatalogEntry = null;
        for (entries) |entry| {
            if (entry.dir or entry.size != size or entry.lba != lba or !std.mem.startsWith(u8, entry.path, prefix)) continue;
            if (file != null) return error.AmbiguousSpecialBattleFile;
            file = entry;
        }
        return file orelse error.MissingSpecialBattleFile;
    }
    fn resolve(self: Reader, table: u32, selector: u8, entries: []const catalog.CatalogEntry, prefix: []const u8) !Route {
        const file = try self.resolveEntry(table, selector, entries, prefix);
        return .{ .selector = selector, .program_path = file.path };
    }
    fn duelsAt(self: Reader, table: u32, entries: []const catalog.CatalogEntry) ![7]catalog.CatalogEntry {
        var programs: [7]catalog.CatalogEntry = undefined;
        for (&programs, 0..) |*program, i| program.* = try self.resolveEntry(table, @intCast(i), entries, "CDROM/260_IKKI/IPRG_");
        return programs;
    }
    fn duels(self: Reader, entries: []const catalog.CatalogEntry) ![7]catalog.CatalogEntry {
        return self.duelsAt(0x800ecb38, entries);
    }
    fn warsAt(self: Reader, table: u32, entries: []const catalog.CatalogEntry) ![17]catalog.CatalogEntry {
        var programs: [17]catalog.CatalogEntry = undefined;
        for (&programs, 0..) |*program, i| program.* = try self.resolveEntry(table, @intCast(i), entries, "CDROM/290_WAR/WAR_");
        return programs;
    }
    fn wars(self: Reader, entries: []const catalog.CatalogEntry) ![17]catalog.CatalogEntry {
        return self.warsAt(0x800ec76c, entries);
    }
};
/// Physical programs from all 17 executable dispatch entries, not 17 scenarios.
pub fn warPrograms(exe: []const u8, entries: []const catalog.CatalogEntry) ![17]catalog.CatalogEntry {
    return (try Reader.init(exe)).wars(entries);
}
pub fn warProgramsAt(exe: []const u8, table_ram: u32, entries: []const catalog.CatalogEntry) ![17]catalog.CatalogEntry {
    return (try Reader.init(exe)).warsAt(table_ram, entries);
}
pub fn duelPrograms(exe: []const u8, entries: []const catalog.CatalogEntry) ![7]catalog.CatalogEntry {
    return (try Reader.init(exe)).duels(entries);
}
pub fn duelProgramsAt(exe: []const u8, table_ram: u32, entries: []const catalog.CatalogEntry) ![7]catalog.CatalogEntry {
    return (try Reader.init(exe)).duelsAt(table_ram, entries);
}
pub fn extract(exe: []const u8, entries: []const catalog.CatalogEntry) !Routes {
    const r = try Reader.init(exe);
    var routes: Routes = undefined;
    for (try r.wars(entries), 0..) |file, i|
        routes.wars[i] = .{ .selector = @intCast(i), .program_path = file.path };
    // 0x53 mode 2 sets global[0x1275]; 80090300 selects the IPRG.
    // At 80090308 selector 6 branches around the read (already resident).
    for (try r.duels(entries), 0..) |file, i|
        routes.duels[i] = .{ .selector = @intCast(i), .program_path = file.path, .previously_loaded = i == 6 };
    return routes;
}
pub fn write(io: std.Io, arena: std.mem.Allocator, dir: std.Io.Dir, exe: []const u8, entries: []const catalog.CatalogEntry) !void {
    const routes = try extract(exe, entries);
    const data = try zon.stringifyCompactAlloc(arena, .{ .schema = "suikoden2-special-battle-routes/1", .wars = routes.wars, .duels = routes.duels });
    defer arena.free(data);
    try dir.writeFile(io, .{ .sub_path = "source_routes.zon", .data = data });
}

test "special battle routes use both location and size rather than ISO order" {
    var exe: [2080]u8 = @splat(0);
    const r: Reader = .{ .load = 0x2000, .exe = &exe };
    std.mem.writeInt(u32, exe[2048..2052], 0x200c, .little);
    std.mem.writeInt(u32, exe[2060..2064], 99, .little);
    std.mem.writeInt(u32, exe[2064..2068], 7, .little);
    const entries = [_]catalog.CatalogEntry{
        .{ .path = "wrong-size", .size = 100, .lba = 7 }, .{ .path = "wrong-address", .size = 99, .lba = 8 },
        .{ .path = "W/real", .size = 99, .lba = 7 },
    };
    const route = try r.resolve(0x2000, 0, &entries, "W/");
    try std.testing.expectEqualStrings("W/real", route.program_path);
    try std.testing.expectError(error.MissingSpecialBattleFile, r.resolve(0x2000, 0, entries[0..2], ""));
    try std.testing.expectError(error.InvalidBattleDispatch, r.resolve(0x2000, 1, &entries, ""));
}
