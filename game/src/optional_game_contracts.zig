//! Source-qualified, data-driven contracts for the three optional games:
//! dice (VB2), the three-cup COIN game and the KARUTA pair board.
//!
//! This module is a *logical* implementation of the source rules. It owns
//! phases, legal inputs, completion gates and restartable result proposals. It
//! owns no money, no story flag, no receipt ledger and no RNG stream: every
//! result is a proposal that the canonical owner must acknowledge atomically
//! with a matching receipt. Presentation (3D dice pips, cup animation, card
//! drawing) is deliberately outside this module and stays a typed blocker in
//! the report.
//!
//! Native rules are cross-checked against the pinned static-analysis export
//! by the reference test. No source RAM address is present here.

const std = @import("std");
const draws_mod = @import("battle_rules");

pub const schema = "suikoden.optional-games.v1";

/// Exact-file SHA-256 of `kit/data/reports/game_reference/optional_game_contracts.json`.
pub const asset_sha256 = [32]u8{
    0xad, 0x0b, 0x2e, 0x2f, 0xf1, 0x10, 0x0b, 0xb2,
    0x22, 0x7e, 0xa6, 0xab, 0x0b, 0xac, 0xea, 0x1d,
    0xfc, 0x62, 0xa7, 0x96, 0x57, 0xb8, 0xcc, 0x65,
    0xc3, 0x74, 0xf0, 0x63, 0x93, 0xf6, 0xf9, 0x53,
};

pub const Draws = draws_mod.Draws;

const rules_mod = @import("optional_game_rules.zig");
const dice_mod = @import("optional_game_dice.zig");
const coin_mod = @import("optional_game_coin.zig");
const karuta_mod = @import("optional_game_karuta.zig");

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------

pub const DiceSpecial = rules_mod.DiceSpecial;
pub const DiceMode = rules_mod.DiceMode;
pub const DiceRules = rules_mod.DiceRules;
pub const CoinRules = rules_mod.CoinRules;
pub const KarutaRound = rules_mod.KarutaRound;
pub const KarutaRules = rules_mod.KarutaRules;

pub const Contracts = struct {
    dice: DiceRules,
    coin: CoinRules,
    karuta: KarutaRules,

    pub const native: Contracts = .{
        .dice = .{
            .modes = .{ .{ .fixed_wager = null, .profit_goal = null }, .{ .fixed_wager = 1000, .profit_goal = null }, .{ .fixed_wager = null, .profit_goal = 5000 } },
            .minimum_balance = 100,
            .balance_cap = 999999,
            .step = 100,
            .increments = .{ 100, 1000 },
            .wager_maximum = 9900,
            .ordinary_min = 1,
            .ordinary_max = 6,
            .specials = .{
                .{ .score = 8, .roller_wins = true, .multiplier = 3 },
                .{ .score = 16, .roller_wins = false, .multiplier = 3 },
                .{ .score = 32, .roller_wins = true, .multiplier = 2 },
                .{ .score = 64, .roller_wins = false, .multiplier = 2 },
                .{ .score = 128, .roller_wins = false, .multiplier = 1 },
            },
            .failure_limit = 3,
            .third_multiplier = 1,
            .tie_when_opponent_zero = true,
        },
        .coin = .{
            .stakes = .{ 100, 1000, 10000 },
            .quit_option = 3,
            .balance_cap = 999999,
            .bases = .{ 15, 7, 4 },
            .ranges = .{ 20, 8, 6 },
            .shuffle_positions = 3,
            .shuffle_steps = 20,
            .motion_high = 32767,
            .cups = 3,
            .reveal_ticks = 70,
            .win_credit_stakes = 2,
            .net_credit_stakes = 2,
            .profit_threshold = 5000,
            .flag_mask = 0x00A00000,
            .flag_value = 0x00200000,
            .result_bit = 0x40,
        },
        .karuta = .{
            .rows = 8,
            .columns = 6,
            .cells = 48,
            .pairs = 24,
            .faces = 108,
            .empty_face = 109,
            .back_face = 108,
            .rounds = .{
                .{ .identities = 5, .record_moves = 900 },
                .{ .identities = 7, .record_moves = 1500 },
                .{ .identities = 10, .record_moves = 2400 },
                .{ .identities = 15, .record_moves = 3300 },
            },
            .quit_round = 4,
            .identity_divisor = 300,
            .row_divisor = 3640,
            .column_divisor = 4681,
            .row_candidates = 9,
            .column_candidates = 8,
            .flip_frames = 11,
            .matched_scale_frames = 6,
            .matched_fade_frames = 21,
            .resolve_frames = 31,
            .deal_ticks = 48,
            .moves_cap = 3600,
            .balance_cap = 999999,
            .flag_mask = 0xA0000000,
            .flag_value = 0x20000000,
            .result_bit = 0x40,
        },
    };

    /// Parse and verify the pinned asset bytes. The digest is the exact-file
    /// identity of `kit/data/reports/game_reference/optional_game_contracts.json`; a regenerated
    /// asset must update it deliberately.
    pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Contracts {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, &digest, &asset_sha256)) return error.AssetIdentityMismatch;
        const families = try rules_mod.parseFamilies(allocator, bytes, schema);
        return .{
            .dice = families.dice,
            .coin = families.coin,
            .karuta = families.karuta,
        };
    }
};

// ---------------------------------------------------------------------------
// Dice
// ---------------------------------------------------------------------------

pub const DiceVariant = dice_mod.DiceVariant;
pub const DicePhase = dice_mod.DicePhase;
pub const DiceOutcome = dice_mod.DiceOutcome;
pub const DiceDecision = dice_mod.DiceDecision;
pub const DiceConsequence = dice_mod.DiceConsequence;
pub const DiceSide = dice_mod.DiceSide;
pub const DiceCompletion = dice_mod.DiceCompletion;
pub const DiceEntry = dice_mod.DiceEntry;
pub const DiceResult = dice_mod.DiceResult;
pub const DicePayout = dice_mod.Payout;
pub const DiceSession = dice_mod.DiceSession;
pub const DiceThrow = dice_mod.Throw;
pub const DiceThrowButtons = dice_mod.ThrowButtons;
pub const DiceThrowControl = dice_mod.ThrowControl;
pub const DiceRoll = dice_mod.Roll;
pub const produceDiceRoll = dice_mod.produceRoll;
pub const scoreDiceFaces = dice_mod.scoreFaces;

// ---------------------------------------------------------------------------
// COIN
// ---------------------------------------------------------------------------

pub const CoinPhase = coin_mod.CoinPhase;
pub const CoinConsequence = coin_mod.CoinConsequence;
pub const CoinCompletion = coin_mod.CoinCompletion;
pub const CoinEntry = coin_mod.CoinEntry;
pub const CoinResult = coin_mod.CoinResult;
pub const CoinSession = coin_mod.CoinSession;

// ---------------------------------------------------------------------------
// KARUTA
// ---------------------------------------------------------------------------

pub const face_count = karuta_mod.face_count;
pub const cell_count = karuta_mod.cell_count;
pub const board_rows = karuta_mod.board_rows;
pub const board_columns = karuta_mod.board_columns;
pub const host_rejection_budget = rules_mod.host_rejection_budget;
pub const KarutaCellState = karuta_mod.KarutaCellState;
pub const KarutaCell = karuta_mod.KarutaCell;
pub const KarutaPhase = karuta_mod.KarutaPhase;
pub const KarutaCompletion = karuta_mod.KarutaCompletion;
pub const KarutaConsequence = karuta_mod.KarutaConsequence;
pub const KarutaEntry = karuta_mod.KarutaEntry;
pub const KarutaResult = karuta_mod.KarutaResult;
pub const KarutaSession = karuta_mod.KarutaSession;
