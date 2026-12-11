//! Japan 1.1 text uses indices into the font uploaded by SLPM_860.17.
//! Each font page contains ten rows of ten 12x12 cells. Keep the rows
//! in disc order so a glyph can be checked directly against the texture.
const std = @import("std");

const rows = [_][]const u8{
    "__________", "_______012", "3456789ABC", "DEFGHIJKLM", "NOPQRSTUVW", "XYZ_______",
    "をぁぃぅぇぉゃゅょっ",
    "あいうえおかきくけこ",
    "さしすせそたちつてと",
    "なにぬねのはひふへほ",
    "まみむめもやゆよわん",
    "らりるれろがぎぐげご",
    "ざじずぜぞだぢづでど",
    "ばびぶべぼぱぴぷぺぽ",
    "ヲァィゥェォャュョッ",
    "アイウエオカキクケコ",
    "サシスセソタチツテト",
    "ナニヌネノハヒフヘホ",
    "マミムメモヤユヨワン",
    "ラリルレロガギグゲゴ",
    "ザジズゼゾダヂヅデド",
    "バビブベボパピプペポ",
    "ー\"ヴ「」（）・、。",
    "♥！？『』／____",
    "＋_______解国",
    "一間来見出村手戦思今",
    "気山知話聞前大金名士",
    "事分中子逃心城日紋章",
    "方仲待守者死女年入会",
    "生男時仕長賊下目度信",
    "使近帰兵隊自用騎屋要",
    "魔必場皇家命本先税最",
    "衛地船上助息願陛備早",
    "食考理奴持君何竜合部",
    "不星世親所準失血法全",
    "首師口決火良北町団足",
    "勢将勝剣旅立風当追代",
    "相切戻負秘配族後結器",
    "回意夜二正少初残期官",
    "覚運礼密彼反茶焦宿集",
    "呼鏡急流友約面無報変",
    "洞動多選清政図術吸逆",
    "顔加明発南頭槍成身終",
    "受指攻工向鬼炎引由娘",
    "忘別払番盗通束設数森",
    "休貴関以領葉夕役味物",
    "内同刀天水真乗取光月",
    "計強旧外花果安牢令乱",
    "野門滅棒父夫任道伝弟",
    "退争進新情私元拠各界",
    "悪々狼連率裏望返武泊",
    "納毒都渡的西呪酒借式",
    "治姿姉込告降虎湖供客",
    "機我奥右老医木特島鉄",
    "調朝着遅択対他狙静神",
    "丈書参高悟件係苦去希",
    "感楽違郎輪満百美抜敗",
    "馬認得敵泥誰体送性色",
    "状焼消小傷住襲次似止",
    "志殺在幸五現継起危岸",
    "開過隠員案料遊勇薬銘",
    "霧未末宝母平伏_売答",
    "登直達素申寝条証瞬弱",
    "実示紙策婚甲庫副形鎧",
    "人主_軍言帝行放東_",
    "黄宮廷背承両文字職亡",
    "昼砦六眠市盟愛力買速",
    "斧遠亭青雷空鉱値段塞",
    "妹才遺宴石板妻婦皿銀",
    "林砲罪_却弓壁忠誠兄",
    "錬油械印揮陣討伐統想",
    "聖嫁寺僧孤魁辰階土叉",
    "奇装悲断三銅義重斬表",
    "誓万忍王庭覇司魂価岩",
    "学館病黒草谷支付園影",
    "第善具_定突撃矢防牙",
    "棍__七桜封球技片_",
    "__利烈旋鳴_和_滸",
};

// An underscore marks a non-text cell or a reading still to be verified.
pub const glyphs = blk: {
    @setEvalBranchQuota(200000);
    var table: [rows.len * 10]?[]const u8 = @splat(null);
    for (rows, 0..) |row, r| {
        var it = std.unicode.Utf8View.initComptime(row).iterator();
        for (0..10) |col| {
            const ch = it.nextCodepointSlice() orelse @compileError("short Japanese font row");
            if (!std.mem.eql(u8, ch, "_")) table[r * 10 + col] = ch;
        }
        if (it.nextCodepointSlice() != null) @compileError("long Japanese font row");
    }
    table[0x10] = " ";
    break :blk table;
};

fn lookup(id: u16) ![]const u8 {
    if (id >= glyphs.len) return error.UnsupportedJapaneseGlyph;
    return glyphs[id] orelse error.UnsupportedJapaneseGlyph;
}

pub const Encoding = enum { compact, little_endian_u16 };

fn readUnit(data: []const u8, pos: *usize, encoding: Encoding) !u16 {
    const width: usize = if (encoding == .compact) 1 else 2;
    if (data.len - pos.* < width) return error.TruncatedJapaneseGlyph;
    const start = pos.*;
    pos.* += width;
    return if (encoding == .compact) data[start] else std.mem.readInt(u16, data[start..][0..2], .little);
}

fn nextCode(data: []const u8, pos: *usize, encoding: Encoding) !u16 {
    const lead = try readUnit(data, pos, encoding);
    if (encoding == .compact and lead >= 1 and lead <= 3) {
        // MAIN.EXE 0x80145B1C..2C. A zero trail is part of the glyph.
        return 0xf8 + ((lead - 1) << 8) + try readUnit(data, pos, encoding);
    }
    return lead;
}

/// Decode one terminated plain-text field within the supplied boundary.
pub fn decode(allocator: std.mem.Allocator, data: []const u8, encoding: Encoding) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < data.len) {
        const id = try nextCode(data, &i, encoding);
        if (id == 0) return out.toOwnedSlice(allocator);
        if (id == 0x0e) {
            try out.append(allocator, '\n');
            continue;
        }
        try out.appendSlice(allocator, try lookup(id));
    }
    return error.UnterminatedJapaneseText;
}

/// The Japanese MAIN item record reserves eight halfwords for the name.
/// A name that fills the field has no terminator before the price.
pub fn itemName(allocator: std.mem.Allocator, field: *const [16]u8) ![]const u8 {
    const terminated = field.* ++ [_]u8{ 0, 0 };
    return decode(allocator, &terminated, .little_endian_u16);
}

test "hero weapon name uses the Japanese staff and fang cells" {
    const a = std.testing.allocator;
    const field = [_]u8{ 0xf6, 1, 0xf7, 2, 0xf8, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    const name = try itemName(a, &field);
    defer a.free(name);
    try std.testing.expectEqualStrings("狼牙棍", name);
}

test "Japanese text decodes equivalent compact and halfword glyphs" {
    const a = std.testing.allocator;
    // A zero trail in bank one is a glyph, even though zero ends a field.
    const compact = try decode(a, &.{ 1, 8, 1, 0, 0x0e, 2, 5, 0x64, 0x70, 0 }, .compact);
    defer a.free(compact);
    try std.testing.expectEqualStrings("手解\n泊まる", compact);
    const wide = try decode(a, &.{ 0xfd, 1, 0x64, 0, 0x70, 0, 0, 0 }, .little_endian_u16);
    defer a.free(wide);
    try std.testing.expectEqualStrings("泊まる", wide);
    try std.testing.expect(std.mem.endsWith(u8, compact, wide));
}

test "Japanese plain text rejects unknown controls, glyphs and incomplete fields" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.UnsupportedJapaneseGlyph, decode(a, &.{ 0x46, 0x04, 0 }, .compact));
    try std.testing.expectError(error.TruncatedJapaneseGlyph, decode(a, &.{ 0x46, 2 }, .compact));
    try std.testing.expectError(error.UnterminatedJapaneseText, decode(a, &.{0x46}, .compact));
    try std.testing.expectError(error.TruncatedJapaneseGlyph, decode(a, &.{ 0x46, 0, 0 }, .little_endian_u16));
    try std.testing.expectError(error.UnsupportedJapaneseGlyph, decode(a, &.{ 0xff, 0xff, 0, 0 }, .little_endian_u16));
}

test "Japanese fixed width item name may occupy all eight halfwords" {
    const a = std.testing.allocator;
    const name = try itemName(a, &.{ 0x61, 0, 0x70, 0, 0x47, 0, 0x3c, 1, 0x10, 0, 0x12, 0, 0x4b, 0, 0x6d, 0 });
    defer a.free(name);
    try std.testing.expectEqualStrings("ふるい本 1かん", name);
}

pub const DialogueToken = union(enum) {
    text: []const u8,
    newline,
    page,
    // Source selector. The textbox settings determine the actual delay.
    timing: u8,
    player_name,
    castle_name,
    recruits_needed,
    levels_needed,
    font_cell: u16,
};

pub const Dialogue = struct {
    encoding: Encoding,
    tokens: []const DialogueToken,
    stored_tokens: ?[]const DialogueToken = null,
};

/// Bank records are individually four-byte aligned. First determine the
/// encoding by consuming the entire bounded record, including its padding.
/// The VA6 bank contains a halfword line among compact strings.
/// Decode one field event dialogue string starting at `data[0]` using MAIN
/// 0x80141564's byte-to-halfword copy termination rule.
pub fn decodeEventDialogue(arena: std.mem.Allocator, data: []const u8) ![]const DialogueToken {
    var prev: u8 = 255;
    var loaded: usize = 0;
    for (data) |byte| {
        if (byte == 0 and prev >= 6) break;
        if (loaded == 481) return error.JapaneseDialogueExceedsEventBuffer;
        prev = byte;
        loaded += 1;
    }
    return decodeTokens(arena, data[0..loaded], .compact);
}

pub fn dialogue(arena: std.mem.Allocator, data: []const u8) !Dialogue {
    const encoding: Encoding = if (hasDialogueEnd(data, .compact)) .compact else if (hasDialogueEnd(data, .little_endian_u16)) .little_endian_u16 else return error.InvalidJapaneseDialogueBoundary;
    // Both event opcodes call MAIN 0x80141564, which copies bytes to
    // halfwords. It stops on NUL except after a bank or control byte.
    // Retain the full stored reading separately when the encodings differ.
    var prev: u8 = 255;
    var loaded: usize = 0;
    for (data) |byte| {
        if (byte == 0 and prev >= 6) break;
        if (loaded == 481) return error.JapaneseDialogueExceedsEventBuffer;
        prev = byte;
        loaded += 1;
    }
    return .{
        .encoding = encoding,
        .tokens = try decodeTokens(arena, data[0..loaded], .compact),
        .stored_tokens = if (encoding == .little_endian_u16) try decodeTokens(arena, data, encoding) else null,
    };
}

fn decodeTokens(arena: std.mem.Allocator, data: []const u8, encoding: Encoding) ![]const DialogueToken {
    var tokens: std.ArrayList(DialogueToken) = .empty;
    var run: std.ArrayList(u8) = .empty;
    var pos: usize = 0;
    while (pos < data.len) {
        const code = try nextCode(data, &pos, encoding);
        const token: DialogueToken = switch (code) {
            0 => break,
            4 => blk: {
                const arg = try readUnit(data, &pos, encoding);
                if (arg >= 16) return error.InvalidJapaneseTiming;
                break :blk .{ .timing = @intCast(arg) };
            },
            5 => switch (try readUnit(data, &pos, encoding)) {
                0 => .player_name,
                1 => .castle_name,
                2 => .recruits_needed,
                3 => .levels_needed,
                else => return error.UnsupportedJapaneseSubstitution,
            },
            0x0d => .page,
            0x0e => .newline,
            // This cell appears in the month/day heading of Ted's diary.
            // Preserve the font reference for the renderer.
            0xec => .{ .font_cell = code },
            else => {
                try run.appendSlice(arena, try lookup(code));
                continue;
            },
        };
        if (run.items.len != 0) try tokens.append(arena, .{ .text = try run.toOwnedSlice(arena) });
        try tokens.append(arena, token);
    }
    if (run.items.len != 0) try tokens.append(arena, .{ .text = try run.toOwnedSlice(arena) });
    return tokens.toOwnedSlice(arena);
}

fn hasDialogueEnd(data: []const u8, encoding: Encoding) bool {
    var pos: usize = 0;
    while (pos < data.len) {
        const code = nextCode(data, &pos, encoding) catch return false;
        if (code == 0) return data.len - pos <= 3 and std.mem.allEqual(u8, data[pos..], 0);
        if (code == 4 or code == 5) _ = readUnit(data, &pos, encoding) catch return false;
    }
    return false;
}

test "Japanese dialogue preserves page breaks, pacing and all four live substitutions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const d = try dialogue(arena.allocator(), &.{
        1, 0, 4, 9, 5, 0, 0xe, 5, 1, 0xd, 5, 2, 5, 3, 0, 0,
    });
    try std.testing.expectEqual(.compact, d.encoding);
    try std.testing.expectEqual(@as(usize, 8), d.tokens.len);
    try std.testing.expectEqualStrings("解", d.tokens[0].text);
    try std.testing.expectEqual(@as(u8, 9), d.tokens[1].timing);
    try std.testing.expect(d.tokens[2] == .player_name and d.tokens[3] == .newline and
        d.tokens[4] == .castle_name and d.tokens[5] == .page and
        d.tokens[6] == .recruits_needed and d.tokens[7] == .levels_needed);
}

test "Japanese dialogue consumes a complete halfword record and rejects damaged records" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const d = try dialogue(a, &.{ 0xdf, 0, 0xdb, 1, 0xe, 0, 0xe0, 0, 0, 0, 0, 0 });
    try std.testing.expectEqual(.little_endian_u16, d.encoding);
    try std.testing.expectEqualStrings("「", d.tokens[0].text);
    const stored = d.stored_tokens.?;
    try std.testing.expectEqualStrings("「果", stored[0].text);
    try std.testing.expect(stored[1] == .newline);
    try std.testing.expectEqualStrings("」", stored[2].text);
    try std.testing.expectError(error.InvalidJapaneseDialogueBoundary, dialogue(a, &.{ 0xdf, 0, 0xff, 0xff }));
    try std.testing.expectError(error.InvalidJapaneseDialogueBoundary, dialogue(a, &.{ 1, 0 }));
    try std.testing.expectError(error.UnsupportedJapaneseSubstitution, dialogue(a, &.{ 5, 4, 0, 0 }));
    try std.testing.expectError(error.InvalidJapaneseTiming, dialogue(a, &.{ 4, 16, 0, 0 }));
}
