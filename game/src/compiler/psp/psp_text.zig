//! Pure-Zig UTF-16LE -> UTF-8 dialogue and string table extractor for PSP
//! *Genso Suikoden I & II* (`gsd1.bin`: 89 text files; `gsd2.bin`: 255 text files).
const std = @import("std");
const psp_iso = @import("psp_iso.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const ExportedTextFile = struct {
    archive: []const u8,
    member: []const u8,
    file: []const u8,
    utf16_bytes: u32,
    utf8_bytes: u32,
    lines: u32,
    sha256: [64]u8,
};

pub const TextSummary = struct {
    files_written: usize,
    total_lines: usize,
    total_utf8_bytes: usize,
};

/// Convert a PSP `.bin` UTF-16LE text section (with optional `FF FE` BOM) to
/// normalized LF-delimited UTF-8.
pub fn decodeUtf16LeToUtf8(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    if (raw.len < 2 or (raw.len & 1) != 0) return error.InvalidUtf16LeLength;
    var start: usize = 0;
    if (raw[0] == 0xFF and raw[1] == 0xFE) start = 2;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, raw.len);

    var i: usize = start;
    while (i + 1 < raw.len) : (i += 2) {
        const unit = std.mem.readInt(u16, raw[i..][0..2], .little);
        if (unit == 0) continue;
        if (unit == '\r') {
            if (i + 3 < raw.len and std.mem.readInt(u16, raw[i + 2 ..][0..2], .little) == '\n') {
                continue;
            }
            try out.append(allocator, '\n');
            continue;
        }
        var cp: u21 = unit;
        if (unit >= 0xD800 and unit <= 0xDBFF) {
            if (i + 3 < raw.len) {
                const low = std.mem.readInt(u16, raw[i + 2 ..][0..2], .little);
                if (low >= 0xDC00 and low <= 0xDFFF) {
                    cp = 0x10000 + (@as(u21, unit - 0xD800) << 10) + @as(u21, low - 0xDC00);
                    i += 2;
                } else {
                    cp = 0xFFFD;
                }
            } else {
                cp = 0xFFFD;
            }
        } else if (unit >= 0xDC00 and unit <= 0xDFFF) {
            cp = 0xFFFD;
        }
        var buf: [4]u8 = undefined;
        const len = try std.unicode.utf8Encode(cp, &buf);
        try out.appendSlice(allocator, buf[0..len]);
    }
    return try out.toOwnedSlice(allocator);
}

fn countLines(utf8: []const u8) u32 {
    if (utf8.len == 0) return 0;
    var lines: u32 = 0;
    for (utf8) |b| if (b == '\n') {
        lines += 1;
    };
    if (utf8[utf8.len - 1] != '\n') lines += 1;
    return lines;
}

pub fn exportArchiveText(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    archive_path: []const u8,
    archive_label: []const u8,
    out_dir: []const u8,
) !TextSummary {
    var gsd = try iso.openGsd(io, allocator, archive_path);
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub_dir = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, archive_label });
    defer allocator.free(sub_dir);
    try cwd.createDirPath(io, sub_dir);

    var manifest: std.ArrayList(ExportedTextFile) = .empty;
    defer {
        for (manifest.items) |m| allocator.free(m.file);
        manifest.deinit(allocator);
    }

    var total_lines: usize = 0;
    var total_bytes: usize = 0;

    for (gsd.entries) |entry| {
        const decoded = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(decoded);
        const hdr = try psp_iso.parseBinHeader(decoded);
        if (hdr.text.length == 0) continue;
        const txt_slice = try hdr.text.slice(decoded);
        if (txt_slice.len < 2 or txt_slice[0] != 0xFF or txt_slice[1] != 0xFE) continue;

        const utf8 = try decodeUtf16LeToUtf8(allocator, txt_slice);
        defer allocator.free(utf8);

        const stem = if (std.mem.endsWith(u8, entry.name, ".bin"))
            entry.name[0 .. entry.name.len - 4]
        else
            entry.name;
        const rel = try std.fmt.allocPrint(allocator, "{s}/{s}.txt", .{ archive_label, stem });
        const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
        defer allocator.free(full);

        try cwd.writeFile(io, .{ .sub_path = full, .data = utf8 });

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(utf8, &digest, .{});
        const lines = countLines(utf8);
        total_lines += lines;
        total_bytes += utf8.len;

        try manifest.append(allocator, .{
            .archive = archive_label,
            .member = entry.name,
            .file = rel,
            .utf16_bytes = hdr.text.length,
            .utf8_bytes = @intCast(utf8.len),
            .lines = lines,
            .sha256 = std.fmt.bytesToHex(digest, .lower),
        });
    }

    const manifest_path = try std.fmt.allocPrint(allocator, "{s}/{s}_manifest.zon", .{ out_dir, archive_label });
    defer allocator.free(manifest_path);
    const manifest_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-text/1",
        .archive = archive_label,
        .files = manifest.items,
    });
    defer allocator.free(manifest_bytes);
    try cwd.writeFile(io, .{ .sub_path = manifest_path, .data = manifest_bytes });

    return .{
        .files_written = manifest.items.len,
        .total_lines = total_lines,
        .total_utf8_bytes = total_bytes,
    };
}

test "decodeUtf16LeToUtf8 decodes BOM, Japanese text, and CRLF" {
    const allocator = std.testing.allocator;
    // BOM + "アイ\r\n"
    const raw = [_]u8{
        0xFF, 0xFE,
        0xA2, 0x30, // ア U+30A2
        0xA4, 0x30, // イ U+30A4
        0x0D, 0x00, // \r
        0x0A, 0x00, // \n
    };
    const utf8 = try decodeUtf16LeToUtf8(allocator, &raw);
    defer allocator.free(utf8);
    try std.testing.expectEqualStrings("アイ\n", utf8);
    try std.testing.expectEqual(@as(u32, 1), countLines(utf8));
}
