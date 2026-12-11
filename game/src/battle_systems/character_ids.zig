//! Battle actor character ID lookup table.

pub const Entry = struct { key: []const u8, id: u8 };

pub const entries = [_]Entry{
    .{ .key = "hero", .id = 8 },
    .{ .key = "gremio", .id = 2 },
    .{ .key = "pahn", .id = 6 },
    .{ .key = "cleo", .id = 1 },
    .{ .key = "ted", .id = 108 },
    .{ .key = "viktor", .id = 35 },
    .{ .key = "odessa", .id = 109 },
    .{ .key = "camille", .id = 3 },
    .{ .key = "taiho", .id = 32 },
    .{ .key = "kuromimi", .id = 14 },
    .{ .key = "kirkis", .id = 4 },
    .{ .key = "valeria", .id = 36 },
    .{ .key = "eileen", .id = 0 },
    .{ .key = "lorelai", .id = 47 },
    .{ .key = "stallion", .id = 75 },
    .{ .key = "yamkoo", .id = 38 },
    .{ .key = "lepant", .id = 30 },
    .{ .key = "krin", .id = 15 },
    .{ .key = "juppo", .id = 39 },
    .{ .key = "kimberly", .id = 45 },
    .{ .key = "humphrey", .id = 21 },
    .{ .key = "kreutz", .id = 74 },
    .{ .key = "mose", .id = 5 },
    .{ .key = "sheena", .id = 62 },
    .{ .key = "hix", .id = 63 },
    .{ .key = "kai", .id = 91 },
    .{ .key = "sydonia", .id = 31 },
    .{ .key = "fukien", .id = 18 },
    .{ .key = "sylvina", .id = 9 },
    .{ .key = "gen", .id = 20 },
    .{ .key = "meg", .id = 76 },
    .{ .key = "luc", .id = 26 },
    .{ .key = "liukan", .id = 7 },
    .{ .key = "ronnie", .id = 13 },
    .{ .key = "kage", .id = 22 },
    .{ .key = "fusulu", .id = 65 },
    .{ .key = "fuma", .id = 55 },
    .{ .key = "mina", .id = 61 },
    .{ .key = "blackman", .id = 73 },
    .{ .key = "kirke", .id = 81 },
    .{ .key = "sarah", .id = 54 },
    .{ .key = "antonio", .id = 101 },
    .{ .key = "lester", .id = 102 },
    .{ .key = "clive", .id = 53 },
    .{ .key = "crowley", .id = 64 },
    .{ .key = "flik", .id = 17 },
    .{ .key = "kasim", .id = 16 },
    .{ .key = "sonya", .id = 10 },
    .{ .key = "futch", .id = 19 },
    .{ .key = "anji", .id = 11 },
    .{ .key = "alen", .id = 48 },
    .{ .key = "varkas", .id = 12 },
    .{ .key = "kamandol", .id = 67 },
    .{ .key = "eikei", .id = 66 },
    .{ .key = "gon", .id = 80 },
    .{ .key = "griffith", .id = 42 },
    .{ .key = "grenseal", .id = 49 },
    .{ .key = "hellion", .id = 59 },
    .{ .key = "kasumi", .id = 23 },
    .{ .key = "kessler", .id = 40 },
    .{ .key = "kanak", .id = 43 },
    .{ .key = "kwanda", .id = 25 },
    .{ .key = "leonardo", .id = 41 },
    .{ .key = "lotte", .id = 56 },
    .{ .key = "rubi", .id = 51 },
    .{ .key = "maas", .id = 70 },
    .{ .key = "mace", .id = 71 },
    .{ .key = "milich", .id = 28 },
    .{ .key = "meese", .id = 69 },
    .{ .key = "morgan", .id = 52 },
    .{ .key = "milia", .id = 29 },
    .{ .key = "moose", .id = 72 },
    .{ .key = "pesmerga", .id = 107 },
    .{ .key = "quincy", .id = 68 },
    .{ .key = "sansuke", .id = 95 },
    .{ .key = "sergei", .id = 92 },
    .{ .key = "tengaar", .id = 33 },
    .{ .key = "warren", .id = 37 },
};

/// The party and battle catalogues retain different spellings for three IDs.
pub fn partyKey(id: u8) ?[]const u8 {
    switch (id) {
        32 => return "tai_ho",
        38 => return "yam_koo",
        65 => return "fu_su_lu",
        else => for (entries) |entry| {
            if (entry.id == id) return entry.key;
        },
    }
    return null;
}

pub fn idOf(key: []const u8) ?u8 {
    for (entries) |entry| if (std.mem.eql(u8, entry.key, key)) return entry.id;
    return null;
}

const std = @import("std");
