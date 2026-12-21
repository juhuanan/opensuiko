//! Static compiler for the one SEC command-window table and DOGU/DISH
//! combat-item mask. The continuation already owns SEC/FST/SLUS acquisition.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const ps1 = @import("compiler_shared").ps1_reader;
const pilot = @import("s2_ordinary_formations").second_pilot;
const Rules = pilot.commands.Rules;

const sec_base: u32 = 0x8002b000;

const Table = struct {
    path: []const u8,
    lba: u32,
    rows: u32,
    sha: []const u8,

    fn matches(t: Table, bytes: []const u8) bool {
        return bytes.len == t.rows * 64 and std.mem.eql(u8, &catalog.sha256Hex(bytes), t.sha);
    }

    fn read(t: Table, io: std.Io, scratch: std.mem.Allocator, image: *disc.Image, rows: []const catalog.CatalogEntry) ![]u8 {
        const entry = try catalog.findEntry(rows, t.path);
        if (entry.dir or entry.lba != t.lba or entry.size != t.rows * 64) return error.UnboundS2CommandSource;
        return image.extract(io, scratch, entry.lba, entry.size);
    }
};
const dogu_table = Table{ .path = "CDROM/280_GAME/DOGU.BIN", .lba = 122126, .rows = Rules.dogu_count, .sha = "944b50b9a50b8d5cc895d71dfdd87af3231ec9a7f2f7cfe3a692899099539223" };
const dish_table = Table{ .path = "CDROM/280_GAME/DISH.BIN", .lba = 122118, .rows = Rules.dish_count, .sha = "d32587624799ac6efdd722127c3a57cbf203efc5605c99f08446a96c890dc352" };

fn checkWords(bytes: []const u8, base: u32, checks: []const [2]u32) !void {
    for (checks) |check| {
        const word = try ps1.readU32(bytes, try ps1.toOffset(base, check[0], bytes.len));
        if (word != check[1]) return error.UnboundS2CommandSource;
    }
}

fn decode(raw: []const u8, exe: []const u8, dogu: []const u8, dish: []const u8) !Rules {
    // The caller has already authenticated SEC and SLUS. Confirm the table
    // consumer, filters, compact scan, and two actual table selection paths.
    try checkWords(raw, sec_base, &.{
        .{ 0x8002cc60, 0x86440002 }, .{ 0x8002cc70, 0x86420000 }, .{ 0x8002cc74, 0x2652000a }, .{ 0x8002cc8c, 0x2a22000a },
        .{ 0x800380bc, 0x346301e8 }, .{ 0x800380f0, 0x9270004a }, .{ 0x80038108, 0x30430070 }, .{ 0x80038110, 0x24020060 },
        .{ 0x8003813c, 0x90620035 }, .{ 0x80038144, 0x30420002 }, .{ 0x8003814c, 0x2402002e }, .{ 0x8003815c, 0x2a020022 },
        .{ 0x80038164, 0x2a02001e }, .{ 0x80038178, 0x2a020056 }, .{ 0x80038180, 0x2a02004b }, .{ 0x8003818c, 0x24050006 },
        .{ 0x800381a0, 0x90620035 }, .{ 0x800381a8, 0x30420002 }, .{ 0x800381c0, 0xa0520119 }, .{ 0x800381f0, 0x0255102a },
    });
    const base = try ps1.readU32(exe, 24);
    if (exe.len < 2048) return error.UnboundS2CommandSource;
    try checkWords(exe[2048..], base, &.{
        .{ 0x80070240, 0x904214ae }, .{ 0x80070250, 0x24a50001 }, .{ 0x80070258, 0x2862001e }, .{ 0x80070260, 0x24840002 },
        .{ 0x8006f538, 0x00111180 }, .{ 0x8006f5c8, 0x00111180 }, .{ 0x8006f5f4, 0x244270cc },
    });
    if (!dogu_table.matches(dogu) or !dish_table.matches(dish)) return error.UnboundS2CommandSource;

    const hi = try ps1.readU32(raw, 0x8002cc50 - sec_base);
    const lo = try ps1.readU32(raw, 0x8002cc54 - sec_base);
    if (hi >> 16 != 0x3c02 or lo >> 16 != 0x2452) return error.UnboundS2CommandSource;
    const signed: i16 = @bitCast(@as(u16, @truncate(lo)));
    const address = (hi << 16) +% @as(u32, @bitCast(@as(i32, signed)));
    const offset = try ps1.toOffset(sec_base, address, raw.len);
    var out = Rules{ .windows = undefined, .dogu = @splat(0), .dish = @splat(0) };
    for (&out.windows, 0..) |*w, i| {
        const start = offset + i * 10;
        w.* = .{
            .kind = try ps1.readI16(raw, start),
            .x = try ps1.readI16(raw, start + 2),
            .y = try ps1.readI16(raw, start + 4),
            .w_cells = try ps1.readI16(raw, start + 6),
            .h_cells = try ps1.readI16(raw, start + 8),
        };
    }
    for (1..dogu_table.rows) |i| {
        if (i == 46 or (i >= 30 and i <= 33) or (i >= 75 and i <= 85)) continue;
        if (dogu[i * 64 + 53] & 2 != 0) out.dogu[i / 8] |= @as(u8, 1) << @intCast(i % 8);
    }
    for (1..dish_table.rows) |i| {
        if (dish[i * 64 + 53] & 2 != 0) out.dish[i / 8] |= @as(u8, 1) << @intCast(i % 8);
    }
    try out.validate();
    return out;
}

pub fn acquire(io: std.Io, scratch: std.mem.Allocator, image: *disc.Image, rows: []const catalog.CatalogEntry, raw: []const u8, exe: []const u8) !Rules {
    const dogu = try dogu_table.read(io, scratch, image, rows);
    defer scratch.free(dogu);
    const dish = try dish_table.read(io, scratch, image, rows);
    defer scratch.free(dish);
    return decode(raw, exe, dogu, dish);
}

test "SEC geometry, retail combat-item masks, and original physical bag prefix" {
    var storage = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer storage.deinit();
    const a = storage.allocator();
    const io = std.testing.io;
    const env = std.testing.environ;
    const sec_path = env.getAlloc(a, "SUIKODEN_TEST_S2_NEXT_PROGRAM") catch return error.SkipZigTest;
    const bag_path = env.getAlloc(a, "SUIKODEN_TEST_S2_ORIGINAL_ACTOR_BANKS") catch return error.SkipZigTest;
    const cwd = std.Io.Dir.cwd();
    const sec = try cwd.readFileAlloc(io, sec_path, a, .limited(1024 * 1024));
    const exe = try cwd.readFileAlloc(io, try env.getAlloc(a, "SUIKODEN_TEST_S2_OPENING_SLUS"), a, .limited(1024 * 1024));
    var banks = try cwd.openDir(io, bag_path, .{});
    defer banks.close(io);
    const dogu = try banks.readFileAlloc(io, "DOGU.BIN", a, .limited(16 * 1024));
    const dish = try banks.readFileAlloc(io, "DISH.BIN", a, .limited(16 * 1024));
    const r = try decode(sec, exe, dogu, dish);
    try std.testing.expectEqualDeep(pilot.commands.Spec{ .kind = 2, .x = 14, .y = -96, .w_cells = 16, .h_cells = 6 }, r.windows[0]);
    try std.testing.expectEqualDeep(pilot.commands.Spec{ .kind = 0, .x = -148, .y = 35, .w_cells = 18, .h_cells = 2 }, r.windows[9]);
    try std.testing.expect(try r.itemOrDish(0x83, 28));
    for ([_]u8{ 0, 30, 33, 46, 75, 85, 92 }) |i| try std.testing.expect(!try r.itemOrDish(0, i));
    try std.testing.expect(try r.itemOrDish(0xe1, 240));
    try std.testing.expect(!try r.itemOrDish(0x60, 241));
    try std.testing.expect(!try r.itemOrDish(0x50, 28));
    var bag: pilot.Bag = .{};
    bag.slots[0] = .{ .item = 28, .item_type = 3 };
    bag.slots[1] = .{ .item = 46, .item_type = 1 };
    bag.slots[27] = .{ .item = 240, .item_type = 0x61 };
    try std.testing.expectEqual(@as(u8, 1), try r.menuCount(&bag));
    try bag.sortForBattle();
    try std.testing.expectEqual(@as(u8, 2), try r.menuCount(&bag));

    var invalid: pilot.Bag = .{};
    invalid.slots[0] = .{ .item = 92, .item_type = 1 };
    try std.testing.expectError(error.UnboundS2CommandItem, r.menuCount(&invalid));
    invalid.slots[0] = .{ .item = 241, .item_type = 0x61 };
    try std.testing.expectError(error.UnboundS2CommandItem, r.menuCount(&invalid));

    var tampered = r;
    tampered.windows[0].w_cells += 1;
    try std.testing.expectError(error.UnboundS2CommandRules, tampered.validate());
    dogu[28 * 64 + 53] ^= 2;
    try std.testing.expectError(error.UnboundS2CommandSource, decode(sec, exe, dogu, dish));
}
