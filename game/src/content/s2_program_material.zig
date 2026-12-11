//! Normalized staging material from the two original PARTYIN relocations.
//! This contains no executable bytes, runtime arguments, callback owner,
//! roster changes or receipt of a live original CD read.
const std = @import("std");

pub const path = "field/s2_party_setup.bin";
pub const filename = "s2_party_setup.bin";
const magic = "S2PSET1\x00";
const record_len = 60;
pub const byte_len = magic.len + 2 * record_len;
// Independent projection of both original extents and their setup instructions.
pub const retail_stamp = "c9558946b25fa5928fd6ac28d9413e8a88b6dc766c1a06af8ba085c5ec7eba19";

pub const Setup = struct {
    args_offset: u16, // GAME global +12CA; not persistent card coordinates
    mode_arg: u8,
    count_arg: u8,
    cid_arg: u8,
    role_arg: u8,
    arg_stride: u8,
    mode_state: u8,
    count_state: u8,
    rows_state: u8, // first accepted CID, not a simple copy of caller entries
    role_state: u8,
    row_stride: u8,
    row_slots: u8, // constructor initializes this many entries; not a source count check
    ids_state: u8, // independent original ID snapshot before matching/compaction

    fn layout(s: Setup) [12]u8 {
        return .{ s.mode_arg, s.count_arg, s.cid_arg, s.role_arg, s.arg_stride, s.mode_state, s.count_state, s.rows_state, s.role_state, s.row_stride, s.row_slots, s.ids_state };
    }

    fn fromLayout(offset: u16, bytes: *const [12]u8) Setup {
        return .{
            .args_offset = offset,
            .mode_arg = bytes[0],
            .count_arg = bytes[1],
            .cid_arg = bytes[2],
            .role_arg = bytes[3],
            .arg_stride = bytes[4],
            .mode_state = bytes[5],
            .count_state = bytes[6],
            .rows_state = bytes[7],
            .role_state = bytes[8],
            .row_stride = bytes[9],
            .row_slots = bytes[10],
            .ids_state = bytes[11],
        };
    }
};

pub const Image = struct {
    selector: u8,
    bank: u1,
    lba: u32,
    size: u32,
    first_word: u32,
    source_sha256: [64]u8,
    setup: Setup,

    fn matches(self: Image, resource: anytype) bool {
        const program = resource.family orelse return false;
        const selected: u1 = switch (resource.selector) {
            27 => 0,
            28 => 1,
            else => return false,
        };
        const expected_file = if (selected == 0) "CDROM/130_SHOP/PARTYIN1.BIN" else "CDROM/130_SHOP/PARTYIN2.BIN";
        const base: u32 = if (selected == 0) 0x8010dc50 else 0x8015dc50;
        return self.selector == resource.selector and self.bank == selected and program.bank == selected and
            self.lba == resource.lba and self.size == resource.size and self.first_word == resource.first_word and
            std.mem.eql(u8, &self.source_sha256, &resource.sha256) and std.mem.eql(u8, expected_file, resource.file) and
            self.first_word == base + 0x2c8 and program.constructor == 0x2c8 and program.update == 0x12d8 and program.handle_bytes == 172;
    }
};

pub fn sha(raw: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

pub fn encode(images: [2]Image) ![byte_len]u8 {
    var raw: [byte_len]u8 = undefined;
    @memcpy(raw[0..magic.len], magic);
    for (images, 0..) |image, index| {
        if (image.selector != 27 + index or image.bank != index) return error.InvalidS2PartySetupImage;
        const dst = raw[magic.len + index * record_len ..][0..record_len];
        dst[0] = image.selector;
        dst[1] = image.bank;
        std.mem.writeInt(u16, dst[2..4], image.setup.args_offset, .little);
        std.mem.writeInt(u32, dst[4..8], image.lba, .little);
        std.mem.writeInt(u32, dst[8..12], image.size, .little);
        std.mem.writeInt(u32, dst[12..16], image.first_word, .little);
        _ = std.fmt.hexToBytes(dst[16..48], &image.source_sha256) catch return error.InvalidS2PartySetupImage;
        dst[48..60].* = image.setup.layout();
    }
    if (!std.mem.eql(u8, &sha(&raw), retail_stamp)) return error.S2PartySetupMismatch;
    return raw;
}

pub const Volume = struct {
    images: [2]Image,

    pub fn open(raw: []const u8, registry: anytype) !Volume {
        const claim = registry.setup_sha256 orelse return error.MissingS2PartySetupClaim;
        if (raw.len != byte_len or !std.mem.eql(u8, raw[0..magic.len], magic)) return error.InvalidS2PartySetupImage;
        if (!std.mem.eql(u8, &claim, retail_stamp) or !std.mem.eql(u8, &sha(raw), &claim)) return error.S2PartySetupMismatch;
        var self: Volume = undefined;
        for (&self.images, 0..) |*image, index| {
            const record = raw[magic.len + index * record_len ..][0..record_len];
            if (record[0] != 27 + index or record[1] != index) return error.InvalidS2PartySetupImage;
            image.* = .{
                .selector = record[0],
                .bank = @intCast(record[1]),
                .lba = std.mem.readInt(u32, record[4..8], .little),
                .size = std.mem.readInt(u32, record[8..12], .little),
                .first_word = std.mem.readInt(u32, record[12..16], .little),
                .source_sha256 = std.fmt.bytesToHex(record[16..48].*, .lower),
                .setup = Setup.fromLayout(std.mem.readInt(u16, record[2..4], .little), record[48..60]),
            };
            const resource = registry.resource(image.selector) orelse return error.UnboundS2PartySetupImage;
            if (!image.matches(resource)) return error.UnboundS2PartySetupImage;
        }
        return self;
    }

    /// Return an owned normalized value for the exact stage resource key,
    /// not a borrowed view of disc bytes or an actual native owner.
    pub fn read(self: *const Volume, resource: anytype) !Image {
        const index: usize = switch (resource.selector) {
            27 => 0,
            28 => 1,
            else => return error.UnboundS2PartySetupImage,
        };
        const image = self.images[index];
        if (!image.matches(resource)) return error.UnboundS2PartySetupImage;
        // Volume may be moved by value, but changing its normalized setup
        // after the strict read must not confer a different interpretation.
        _ = try encode(self.images);
        return image;
    }
};
