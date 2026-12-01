const replay = @import("replay/story.zig");

test "canonical continuous New Game story through full and partial-roster credits" {
    try replay.replayNewGameThroughCredits();
}

test "Toran banquet reaches the intruder" {
    try replay.replayToranBanquet();
}

test "earned Toran checkpoint through the intruder" {
    try replay.replayFromCheckpoint(.toran);
}

test "earned final council checkpoint through partial-roster credits" {
    try replay.replayFromCheckpoint(.final_partial);
}

test "earned final council checkpoint through full-roster credits" {
    try replay.replayFromCheckpoint(.final_full);
}
