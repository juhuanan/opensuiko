//! ISO9660 VFS, `PARAM.SFO` / `UMD_DATA.BIN` metadata, and `GSD2` archive
//! reader for PSP *Genso Suikoden I & II* (`ULJM-05086`).
//!
//! Archive provenance (verified statically against `ULJM-05086` v2.00):
//! - `PSP_GAME/USRDIR/bin/gsd1.bin`: 226 GZIP-compressed Suikoden I `.bin` files.
//! - `PSP_GAME/USRDIR/bin/gsd2.bin`: 720 GZIP-compressed Suikoden II `.bin` files.
//! - Each `GSD2` container has a 112-byte header (`"GSD2"`, total size,
//!   alignment `0x800`, record size `0x50`, file count, data offset `0x14000`),
//!   followed by `count` 80-byte entries (`id`, `offset`, `zsize`, `dsize`,
//!   `dummy`, `flag`, 56-byte NUL-padded ASCII name).
//! - Every inflated `.bin` member starts with a 128-byte (`0x80`) header:
//!   `w[0] = total_size`, `w[1]/w[5] = sec1 (len, off)`,
//!   `w[2]/w[6] = sec2 (len, off)`, `w[3]/w[7] = utf16le text (len, off)`.
const std = @import("std");
const disc = @import("compiler_shared").disc;

pub const gsd2_magic = "GSD2";
pub const gsd2_header_bytes: usize = 112;
pub const gsd2_entry_bytes: usize = 80;
pub const bin_header_bytes: usize = 0x80;

pub const ReleaseId = enum {
    gensou_suikoden_1_2_jp,
    unknown_psp,
};

pub const IsoEntry = struct {
    path: []const u8,
    lba: u64,
    size: u64,
};

pub const SfoInfo = struct {
    disc_id: []const u8 = "",
    disc_version: []const u8 = "",
    title: []const u8 = "",
    psp_system_ver: []const u8 = "",
};

pub const Info = struct {
    release: ReleaseId,
    volume_id: []const u8,
    umd_data: []const u8,
    sfo: SfoInfo,
    iso_files: usize,
};

pub const GsdEntry = struct {
    id: u32,
    offset: u32,
    zsize: u32,
    dsize: u32,
    dummy: u32,
    flag: u32,
    name: []const u8,
};

pub const BinSection = struct {
    offset: u32,
    length: u32,

    pub fn slice(self: BinSection, raw: []const u8) ![]const u8 {
        if (self.length == 0) return raw[0..0];
        const start: usize = self.offset;
        const end = try std.math.add(usize, start, self.length);
        if (end > raw.len) return error.InvalidBinSectionBounds;
        return raw[start..end];
    }
};

pub const BinHeader = struct {
    total_size: u32,
    sec1: BinSection,
    sec2: BinSection,
    text: BinSection,
    extra_size: u32,
};

pub const GsdArchive = struct {
    allocator: std.mem.Allocator,
    base_lba: u64,
    archive_size: u64,
    total_size: u32,
    entries: []GsdEntry,
    by_name: std.StringHashMapUnmanaged(usize),

    pub fn open(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, iso_entry: IsoEntry) !GsdArchive {
        if (iso_entry.size < gsd2_header_bytes) return error.InvalidGsdArchive;
        const hdr = try image.extract(io, allocator, iso_entry.lba, gsd2_header_bytes);
        defer allocator.free(hdr);
        if (!std.mem.eql(u8, hdr[0..4], gsd2_magic)) return error.InvalidGsdMagic;
        const total_size = std.mem.readInt(u32, hdr[8..12], .little);
        const count = std.mem.readInt(u32, hdr[20..24], .little);
        const table_bytes = try std.math.mul(usize, count, gsd2_entry_bytes);
        const meta_end = try std.math.add(usize, gsd2_header_bytes, table_bytes);
        if (meta_end > iso_entry.size) return error.InvalidGsdTable;

        const meta_buf = try image.extract(io, allocator, iso_entry.lba, meta_end);
        defer allocator.free(meta_buf);

        const entries = try allocator.alloc(GsdEntry, count);
        errdefer {
            for (entries) |e| if (e.name.len > 0) allocator.free(e.name);
            allocator.free(entries);
        }
        @memset(entries, .{
            .id = 0,
            .offset = 0,
            .zsize = 0,
            .dsize = 0,
            .dummy = 0,
            .flag = 0,
            .name = "",
        });

        var by_name: std.StringHashMapUnmanaged(usize) = .empty;
        errdefer by_name.deinit(allocator);

        for (0..count) |i| {
            const rec = meta_buf[gsd2_header_bytes + i * gsd2_entry_bytes ..][0..gsd2_entry_bytes];
            const id = std.mem.readInt(u32, rec[0..4], .little);
            const offset = std.mem.readInt(u32, rec[4..8], .little);
            const zsize = std.mem.readInt(u32, rec[8..12], .little);
            const dsize = std.mem.readInt(u32, rec[12..16], .little);
            const dummy = std.mem.readInt(u32, rec[16..20], .little);
            const flag = std.mem.readInt(u32, rec[20..24], .little);
            const raw_name = rec[24..80];
            const nul_pos = std.mem.indexOfScalar(u8, raw_name, 0) orelse raw_name.len;
            const trimmed = std.mem.trim(u8, raw_name[0..nul_pos], " \t\r\n");
            if (trimmed.len == 0) return error.InvalidGsdEntryName;
            if (@as(u64, offset) + @as(u64, zsize) > iso_entry.size) return error.GsdEntryOutOfBounds;
            const name_copy = try allocator.dupe(u8, trimmed);
            entries[i] = .{
                .id = id,
                .offset = offset,
                .zsize = zsize,
                .dsize = dsize,
                .dummy = dummy,
                .flag = flag,
                .name = name_copy,
            };
            try by_name.put(allocator, name_copy, i);
        }

        return .{
            .allocator = allocator,
            .base_lba = iso_entry.lba,
            .archive_size = iso_entry.size,
            .total_size = total_size,
            .entries = entries,
            .by_name = by_name,
        };
    }

    pub fn deinit(self: *GsdArchive) void {
        self.by_name.deinit(self.allocator);
        for (self.entries) |e| self.allocator.free(e.name);
        self.allocator.free(self.entries);
    }

    pub fn find(self: *const GsdArchive, name: []const u8) ?GsdEntry {
        const idx = self.by_name.get(name) orelse return null;
        return self.entries[idx];
    }

    pub fn readCompressed(self: *const GsdArchive, io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entry: GsdEntry) ![]u8 {
        const abs_off: u64 = self.base_lba * disc.logical_payload_bytes + entry.offset;
        const start_lba = abs_off / disc.logical_payload_bytes;
        const skip: usize = @intCast(abs_off % disc.logical_payload_bytes);
        const raw = try image.extract(io, allocator, start_lba, skip + entry.zsize);
        defer allocator.free(raw);
        return try allocator.dupe(u8, raw[skip .. skip + entry.zsize]);
    }

    pub fn extractEntry(self: *const GsdArchive, io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entry: GsdEntry) ![]u8 {
        const gz = try self.readCompressed(io, allocator, image, entry);
        defer allocator.free(gz);
        return try inflateGzip(allocator, gz);
    }

    pub fn extractNamed(self: *const GsdArchive, io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, name: []const u8) ![]u8 {
        const entry = self.find(name) orelse return error.GsdEntryNotFound;
        return try self.extractEntry(io, allocator, image, entry);
    }
};

pub fn inflateGzip(allocator: std.mem.Allocator, gz_bytes: []const u8) ![]u8 {
    if (gz_bytes.len < 18 or gz_bytes[0] != 0x1F or gz_bytes[1] != 0x8B or gz_bytes[2] != 0x08) {
        return error.InvalidGzipMagic;
    }
    const flate = std.compress.flate;
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);

    var input = std.Io.Reader.fixed(gz_bytes);
    var stream = flate.Decompress.init(&input, .gzip, window);

    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();

    var scratch: [8192]u8 = undefined;
    while (true) {
        const n = try stream.reader.readSliceShort(&scratch);
        if (n == 0) break;
        try out.writer.writeAll(scratch[0..n]);
    }
    return try out.toOwnedSlice();
}

pub fn parseBinHeader(raw: []const u8) !BinHeader {
    if (raw.len < bin_header_bytes) return error.BinTooShort;
    const total_size = std.mem.readInt(u32, raw[0..4], .little);
    if (total_size != raw.len) return error.BinSizeMismatch;
    return .{
        .total_size = total_size,
        .sec1 = .{
            .length = std.mem.readInt(u32, raw[4..8], .little),
            .offset = std.mem.readInt(u32, raw[20..24], .little),
        },
        .sec2 = .{
            .length = std.mem.readInt(u32, raw[8..12], .little),
            .offset = std.mem.readInt(u32, raw[24..28], .little),
        },
        .text = .{
            .length = std.mem.readInt(u32, raw[12..16], .little),
            .offset = std.mem.readInt(u32, raw[28..32], .little),
        },
        .extra_size = std.mem.readInt(u32, raw[16..20], .little),
    };
}

pub fn parseSfo(allocator: std.mem.Allocator, data: []const u8) !SfoInfo {
    if (data.len < 20 or !std.mem.eql(u8, data[0..4], "\x00PSF")) return error.InvalidSfo;
    const key_off = std.mem.readInt(u32, data[8..12], .little);
    const data_off = std.mem.readInt(u32, data[12..16], .little);
    const count = std.mem.readInt(u32, data[16..20], .little);
    var info: SfoInfo = .{};
    for (0..count) |i| {
        const off = 20 + i * 16;
        if (off + 16 > data.len) break;
        const k_rel = std.mem.readInt(u16, data[off..][0..2], .little);
        const fmt = std.mem.readInt(u16, data[off + 2 ..][0..2], .little);
        const dlen = std.mem.readInt(u32, data[off + 4 ..][0..4], .little);
        const d_rel = std.mem.readInt(u32, data[off + 12 ..][0..4], .little);
        const k_start: usize = @intCast(key_off + k_rel);
        if (k_start >= data.len) continue;
        const k_end = std.mem.indexOfScalarPos(u8, data, k_start, 0) orelse data.len;
        const key = data[k_start..k_end];
        if (fmt != 0x0204) continue;
        const v_start: usize = @intCast(data_off + d_rel);
        const v_end = @min(data.len, v_start + @as(usize, @intCast(dlen)));
        if (v_start > v_end) continue;
        const val = std.mem.trimEnd(u8, data[v_start..v_end], "\x00");
        if (std.mem.eql(u8, key, "DISC_ID")) {
            info.disc_id = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, key, "DISC_VERSION")) {
            info.disc_version = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, key, "TITLE")) {
            info.title = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, key, "PSP_SYSTEM_VER")) {
            info.psp_system_ver = try allocator.dupe(u8, val);
        }
    }
    return info;
}

pub const PspIso = struct {
    allocator: std.mem.Allocator,
    image: disc.Image,
    entries: []IsoEntry,
    by_path: std.StringHashMapUnmanaged(usize),
    info: Info,

    pub fn open(io: std.Io, allocator: std.mem.Allocator, environ: *std.process.Environ.Map, iso_path: []const u8) !PspIso {
        const ctx: disc.Context = .{ .io = io, .allocator = allocator, .environ = environ };
        var image = try disc.resolve(ctx, iso_path);
        errdefer image.close(io);

        const pvd = try image.extract(io, allocator, 16, disc.logical_payload_bytes);
        defer allocator.free(pvd);
        if (pvd[0] != 1 or !std.mem.eql(u8, pvd[1..6], "CD001")) return error.MissingIsoPvd;

        const volume_id = try allocator.dupe(u8, std.mem.trim(u8, pvd[40..72], " \x00"));
        errdefer allocator.free(volume_id);

        const root_lba = std.mem.readInt(u32, pvd[156 + 2 ..][0..4], .little);
        const root_size = std.mem.readInt(u32, pvd[156 + 10 ..][0..4], .little);

        var list: std.ArrayList(IsoEntry) = .empty;
        errdefer {
            for (list.items) |e| allocator.free(e.path);
            list.deinit(allocator);
        }
        try walkDir(io, allocator, &image, root_lba, root_size, "", &list);

        const entries = try list.toOwnedSlice(allocator);
        var by_path: std.StringHashMapUnmanaged(usize) = .empty;
        errdefer by_path.deinit(allocator);
        for (entries, 0..) |e, i| {
            try by_path.put(allocator, e.path, i);
        }

        var umd_data: []const u8 = "";
        if (by_path.get("UMD_DATA.BIN")) |idx| {
            const raw = try image.extract(io, allocator, entries[idx].lba, entries[idx].size);
            defer allocator.free(raw);
            umd_data = try allocator.dupe(u8, std.mem.trim(u8, raw, " \r\n\x00"));
        }

        var sfo: SfoInfo = .{};
        if (by_path.get("PSP_GAME/PARAM.SFO")) |idx| {
            const raw = try image.extract(io, allocator, entries[idx].lba, entries[idx].size);
            defer allocator.free(raw);
            sfo = try parseSfo(allocator, raw);
        }

        const release: ReleaseId = if (std.mem.eql(u8, sfo.disc_id, "ULJM05086") and
            by_path.contains("PSP_GAME/USRDIR/bin/gsd1.bin") and
            by_path.contains("PSP_GAME/USRDIR/bin/gsd2.bin"))
            .gensou_suikoden_1_2_jp
        else
            .unknown_psp;

        return .{
            .allocator = allocator,
            .image = image,
            .entries = entries,
            .by_path = by_path,
            .info = .{
                .release = release,
                .volume_id = volume_id,
                .umd_data = umd_data,
                .sfo = sfo,
                .iso_files = entries.len,
            },
        };
    }

    pub fn close(self: *PspIso, io: std.Io) void {
        self.by_path.deinit(self.allocator);
        for (self.entries) |e| self.allocator.free(e.path);
        self.allocator.free(self.entries);
        self.allocator.free(self.info.volume_id);
        if (self.info.umd_data.len > 0) self.allocator.free(self.info.umd_data);
        if (self.info.sfo.disc_id.len > 0) self.allocator.free(self.info.sfo.disc_id);
        if (self.info.sfo.disc_version.len > 0) self.allocator.free(self.info.sfo.disc_version);
        if (self.info.sfo.title.len > 0) self.allocator.free(self.info.sfo.title);
        if (self.info.sfo.psp_system_ver.len > 0) self.allocator.free(self.info.sfo.psp_system_ver);
        self.image.close(io);
    }

    pub fn find(self: *const PspIso, path: []const u8) ?IsoEntry {
        const idx = self.by_path.get(path) orelse return null;
        return self.entries[idx];
    }

    pub fn readFile(self: *PspIso, io: std.Io, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
        const entry = self.find(path) orelse return error.IsoFileNotFound;
        return try self.image.extract(io, allocator, entry.lba, entry.size);
    }

    pub fn openGsd(self: *PspIso, io: std.Io, allocator: std.mem.Allocator, path: []const u8) !GsdArchive {
        const entry = self.find(path) orelse return error.IsoFileNotFound;
        return try GsdArchive.open(io, allocator, &self.image, entry);
    }
};

fn walkDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    lba: u64,
    size: u64,
    prefix: []const u8,
    out: *std.ArrayList(IsoEntry),
) !void {
    const buf = try image.extract(io, allocator, lba, size);
    defer allocator.free(buf);
    var pos: usize = 0;
    while (pos < buf.len) {
        const rec_len = buf[pos];
        if (rec_len == 0) {
            pos = ((pos / disc.logical_payload_bytes) + 1) * disc.logical_payload_bytes;
            continue;
        }
        if (pos + rec_len > buf.len or rec_len < 33) break;
        const rec = buf[pos .. pos + rec_len];
        pos += rec_len;
        const elba = std.mem.readInt(u32, rec[2..6], .little);
        const esize = std.mem.readInt(u32, rec[10..14], .little);
        const flags = rec[25];
        const nlen = rec[32];
        if (33 + nlen > rec.len) continue;
        const raw_name = rec[33 .. 33 + nlen];
        if (raw_name.len == 1 and (raw_name[0] == 0 or raw_name[0] == 1)) continue;
        const semi = std.mem.indexOfScalar(u8, raw_name, ';') orelse raw_name.len;
        const clean_name = raw_name[0..semi];
        const full = if (prefix.len == 0)
            try allocator.dupe(u8, clean_name)
        else
            try std.fmt.allocPrint(allocator, "{s}/{s}", .{ prefix, clean_name });
        if ((flags & 0x02) != 0) {
            defer allocator.free(full);
            try walkDir(io, allocator, image, elba, esize, full, out);
        } else {
            try out.append(allocator, .{ .path = full, .lba = elba, .size = esize });
        }
    }
}

test "inflateGzip round-trips flate gzip payload" {
    const allocator = std.testing.allocator;
    const sample = "Genso Suikoden PSP GSD2 gzip payload test 1234567890!";
    var compressed = try std.Io.Writer.Allocating.initCapacity(allocator, 256);
    defer compressed.deinit();
    const flate = std.compress.flate;
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    var stream = try flate.Compress.init(&compressed.writer, window, .gzip, .default);
    try stream.writer.writeAll(sample);
    try stream.finish();

    const decoded = try inflateGzip(allocator, compressed.written());
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings(sample, decoded);
}

test "parseBinHeader validates total size and section bounds" {
    var raw: [0x120]u8 = @splat(0);
    std.mem.writeInt(u32, raw[0..4], raw.len, .little);
    std.mem.writeInt(u32, raw[4..8], 0x80, .little);
    std.mem.writeInt(u32, raw[12..16], 0x20, .little);
    std.mem.writeInt(u32, raw[20..24], 0x80, .little);
    std.mem.writeInt(u32, raw[28..32], 0x100, .little);

    const hdr = try parseBinHeader(&raw);
    try std.testing.expectEqual(@as(u32, 0x120), hdr.total_size);
    try std.testing.expectEqual(@as(usize, 0x80), (try hdr.sec1.slice(&raw)).len);
    try std.testing.expectEqual(@as(usize, 0), (try hdr.sec2.slice(&raw)).len);
    try std.testing.expectEqual(@as(usize, 0x20), (try hdr.text.slice(&raw)).len);
}
