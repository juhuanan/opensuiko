//! ISO9660/Joliet VFS and release identifier for 1998 Windows Suikoden PC ISOs
//! (JP `SUIKODEN.ISO`, CN `Chinese-NS-Suikoden PC.iso`, KR `SUIKOKR.ISO`).
//!
//! Transparently indexes InstallShield v3 `_SETUP.1` (`FDATA/*`) on JP/CN
//! discs when loose `FDATA/` is absent, so all downstream PC extractors see one
//! uniform uppercase path space across all three releases.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const pc_is3 = @import("pc_is3.zig");

pub const ReleaseId = enum {
    japan_pc,
    china_pc,
    korea_pc,
    unknown_pc,
};

pub const SourceKind = enum { iso, setup1 };

pub const AssetEntry = struct {
    path: []const u8,
    size: u64,
    source: SourceKind,
    lba: u64,
    archive_offset: u32 = 0,
    compressed_size: u32 = 0,
};

pub const Info = struct {
    release: ReleaseId,
    joliet: bool,
    iso_files: usize,
    setup1_files: usize,
    has_loose_fdata: bool,
    volume_id_hex: [64]u8,
    volume_id_len: usize,
};

pub const PcIso = struct {
    allocator: std.mem.Allocator,
    image: disc.Image,
    entries: []AssetEntry,
    by_path: std.StringHashMapUnmanaged(usize),
    setup1_bytes: ?[]u8 = null,
    info: Info,

    pub fn open(io: std.Io, allocator: std.mem.Allocator, environ: *std.process.Environ.Map, iso_path: []const u8) !PcIso {
        const ctx: disc.Context = .{ .io = io, .allocator = allocator, .environ = environ };
        var image = try disc.resolve(ctx, iso_path);
        errdefer image.close(io);

        var pvd: ?[]u8 = null;
        defer if (pvd) |buf| allocator.free(buf);
        var joliet: ?[]u8 = null;
        defer if (joliet) |buf| allocator.free(buf);

        for (16..32) |lba| {
            const sec = try image.extract(io, allocator, lba, disc.logical_payload_bytes);
            if (!std.mem.eql(u8, sec[1..6], "CD001")) {
                allocator.free(sec);
                break;
            }
            if (sec[0] == 1 and pvd == null) {
                pvd = sec;
            } else if (sec[0] == 2 and joliet == null and
                (std.mem.eql(u8, sec[88..91], "%/@") or std.mem.eql(u8, sec[88..91], "%/C") or std.mem.eql(u8, sec[88..91], "%/E")))
            {
                joliet = sec;
            } else if (sec[0] == 255) {
                allocator.free(sec);
                break;
            } else {
                allocator.free(sec);
            }
        }
        const pvd_sec = pvd orelse return error.MissingIsoPvd;
        const root_vd = joliet orelse pvd_sec;
        const use_joliet = joliet != null;

        const root_lba = std.mem.readInt(u32, root_vd[156 + 2 ..][0..4], .little);
        const root_size = std.mem.readInt(u32, root_vd[156 + 10 ..][0..4], .little);

        var list: std.ArrayList(AssetEntry) = .empty;
        errdefer list.deinit(allocator);
        try walkDir(io, allocator, &image, root_lba, root_size, "", use_joliet, &list);

        const iso_file_count = list.items.len;
        var has_loose_fdata = false;
        var setup1_entry: ?AssetEntry = null;
        for (list.items) |entry| {
            if (std.mem.startsWith(u8, entry.path, "FDATA/")) has_loose_fdata = true;
            if (std.mem.eql(u8, entry.path, "_SETUP.1")) setup1_entry = entry;
        }

        var by_path: std.StringHashMapUnmanaged(usize) = .empty;
        errdefer by_path.deinit(allocator);
        for (list.items, 0..) |entry, i| {
            try by_path.put(allocator, entry.path, i);
        }

        var setup1_bytes: ?[]u8 = null;
        var setup1_added: usize = 0;
        if (!has_loose_fdata) {
            if (setup1_entry) |s1| {
                const raw = try image.extract(io, allocator, s1.lba, s1.size);
                setup1_bytes = raw;
                const toc = try pc_is3.parseToc(allocator, raw);
                defer allocator.free(toc);
                for (toc) |te| {
                    if (by_path.contains(te.path)) {
                        allocator.free(te.path);
                        continue;
                    }
                    const idx = list.items.len;
                    try list.append(allocator, .{
                        .path = te.path,
                        .size = te.uncompressed_size,
                        .source = .setup1,
                        .lba = s1.lba,
                        .archive_offset = te.data_offset,
                        .compressed_size = te.compressed_size,
                    });
                    try by_path.put(allocator, te.path, idx);
                    setup1_added += 1;
                }
            }
        }

        // Verify this looks like a Suikoden PC disc (must have DATA/CHARA/FACE/HERO.CBM).
        if (!by_path.contains("DATA/CHARA/FACE/HERO.CBM")) return error.NotSuikodenPcDisc;

        const vol_trimmed = std.mem.trimEnd(u8, pvd_sec[40..72], " \x00");
        const release: ReleaseId = if (has_loose_fdata)
            .korea_pc
        else if (use_joliet and std.mem.eql(u8, vol_trimmed, "Suikoden"))
            .china_pc
        else if (vol_trimmed.len >= 4 and vol_trimmed[0] == 0x8C and vol_trimmed[1] == 0xB6)
            .japan_pc
        else
            .unknown_pc;

        var vol_hex: [64]u8 = @splat('0');
        const hex_digits = "0123456789abcdef";
        const copy_len = @min(vol_trimmed.len, 32);
        for (0..copy_len) |i| {
            vol_hex[i * 2] = hex_digits[vol_trimmed[i] >> 4];
            vol_hex[i * 2 + 1] = hex_digits[vol_trimmed[i] & 0x0F];
        }

        const owned_entries = try list.toOwnedSlice(allocator);
        return .{
            .allocator = allocator,
            .image = image,
            .entries = owned_entries,
            .by_path = by_path,
            .setup1_bytes = setup1_bytes,
            .info = .{
                .release = release,
                .joliet = use_joliet,
                .iso_files = iso_file_count,
                .setup1_files = setup1_added,
                .has_loose_fdata = has_loose_fdata,
                .volume_id_hex = vol_hex,
                .volume_id_len = copy_len * 2,
            },
        };
    }

    pub fn close(self: *PcIso, io: std.Io) void {
        self.image.close(io);
    }

    pub fn find(self: *const PcIso, upper_path: []const u8) ?AssetEntry {
        const idx = self.by_path.get(upper_path) orelse return null;
        return self.entries[idx];
    }

    pub fn read(self: *PcIso, io: std.Io, allocator: std.mem.Allocator, upper_path: []const u8) ![]u8 {
        const entry = self.find(upper_path) orelse return error.PcAssetMissing;
        return self.readEntry(io, allocator, entry);
    }

    pub fn readEntry(self: *PcIso, io: std.Io, allocator: std.mem.Allocator, entry: AssetEntry) ![]u8 {
        return switch (entry.source) {
            .iso => self.image.extract(io, allocator, entry.lba, entry.size),
            .setup1 => {
                const raw = self.setup1_bytes orelse return error.Setup1NotLoaded;
                const slice = raw[entry.archive_offset .. entry.archive_offset + entry.compressed_size];
                return pc_is3.explode(allocator, slice, @intCast(entry.size));
            },
        };
    }
};

fn decodeJolietUpperAscii(allocator: std.mem.Allocator, raw_utf16be: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i + 1 < raw_utf16be.len) : (i += 2) {
        const code = std.mem.readInt(u16, raw_utf16be[i .. i + 2][0..2], .big);
        if (code == ';') break;
        const ch: u8 = if (code < 128) std.ascii.toUpper(@intCast(code)) else '_';
        try out.append(allocator, ch);
    }
    return out.toOwnedSlice(allocator);
}

fn decodeIsoUpperAscii(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    const semi = std.mem.indexOfScalar(u8, raw, ';') orelse raw.len;
    const trimmed = raw[0..semi];
    const out = try allocator.alloc(u8, trimmed.len);
    for (trimmed, out) |c, *dst| dst.* = std.ascii.toUpper(c);
    return out;
}

fn walkDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    lba: u64,
    size: u64,
    prefix: []const u8,
    use_joliet: bool,
    list: *std.ArrayList(AssetEntry),
) !void {
    const data = try image.extract(io, allocator, lba, size);
    defer allocator.free(data);

    var off: usize = 0;
    while (off < data.len) {
        const rec_len = data[off];
        if (rec_len == 0) {
            off = ((off / 2048) + 1) * 2048;
            continue;
        }
        if (off + rec_len > data.len or rec_len < 33) return error.InvalidIsoRecord;
        const rec = data[off .. off + rec_len];
        const flags = rec[25];
        const elba = std.mem.readInt(u32, rec[2..6], .little);
        const esize = std.mem.readInt(u32, rec[10..14], .little);
        const nlen = rec[32];
        if (33 + nlen > rec.len) return error.InvalidIsoRecord;
        const raw_name = rec[33 .. 33 + nlen];
        if (!(nlen == 1 and (raw_name[0] == 0 or raw_name[0] == 1))) {
            const name = if (use_joliet)
                try decodeJolietUpperAscii(allocator, raw_name)
            else
                try decodeIsoUpperAscii(allocator, raw_name);
            const path = if (prefix.len == 0)
                name
            else blk: {
                defer allocator.free(name);
                break :blk try std.fmt.allocPrint(allocator, "{s}/{s}", .{ prefix, name });
            };
            if ((flags & 2) != 0) {
                defer allocator.free(path);
                try walkDir(io, allocator, image, elba, esize, path, use_joliet, list);
            } else {
                try list.append(allocator, .{
                    .path = path,
                    .size = esize,
                    .source = .iso,
                    .lba = elba,
                });
            }
        }
        off += rec_len;
    }
}

pub fn sha256Hex(data: []const u8) [64]u8 {
    return catalog.sha256Hex(data);
}

test "Joliet UTF-16BE and ISO9660 names normalize to uppercase without version suffix" {
    const allocator = std.testing.allocator;
    const j = try decodeJolietUpperAscii(allocator, &.{ 0, 'H', 0, 'e', 0, 'r', 0, 'o', 0, '.', 0, 'c', 0, 'b', 0, 'm', 0, ';', 0, '1' });
    defer allocator.free(j);
    try std.testing.expectEqualStrings("HERO.CBM", j);

    const p = try decodeIsoUpperAscii(allocator, "vaa.cbm;1");
    defer allocator.free(p);
    try std.testing.expectEqualStrings("VAA.CBM", p);
}
