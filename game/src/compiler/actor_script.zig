//! Static framing shared by the battle and item compiler consumers.
//! Lengths are in halfwords, from kit/tools/actor_script.py (MAIN dispatch
//! table at 0x8016BABC). Neither a length nor an opcode implies admission.
pub const op_len_hw = [_]?u8{
    0, 0, 1, 2, 2, 1, 2, 2, 2, 2, 2, // 0..10
    2, 2, 2, 2, 3, 3, 5, 5, 5, 6, // 11..20
    1, 2, 9, 7, 4, 3, 3, 3, 3, 2, // 21..30
    2, 4, 6, 2, 3, null, 2, 1, 1, // 31..39
    3, 4, null, 4, 3, // 40..44
};
