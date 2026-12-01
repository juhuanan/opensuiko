//! Embedded data and digests for canonical opening campaign stages.

pub const canonical_start = struct {
    pub const zon = @embedFile("opening/canonical_start.zon");
    pub const asset_sha256 = "16cca0c19f04dcfbe5208dd3ea09726703eb38b75a50f0930c75bdffbab6ef58";
};

pub const palace_routes = struct {
    pub const manifest_zon = @embedFile("opening/palace_routes/vaa_palace_routes.zon");
    pub const room0_zon = @embedFile("opening/palace_routes/vaa_room0_routes.zon");
    pub const room1_zon = @embedFile("opening/palace_routes/vaa_room1_routes.zon");
    pub const room2_zon = @embedFile("opening/palace_routes/vaa_room2_routes.zon");
    pub const room10_zon = @embedFile("opening/palace_routes/vaa_room10_routes.zon");
    pub const manifest_sha256 = "315cb9a83da356a768f196ea0181e452a431bc9f28779463d799f24b92082573";
};

pub const destination = struct {
    pub const zon = @embedFile("opening/palace_routes/destination.zon");
    pub const ground_zon = @embedFile("opening/palace_routes/destination_ground.zon");
    pub const asset_sha256 = "a1ffa5f23652413d1c87a66d79d677f93d677e839544c8d1663d58ce2bf83d0a";
    pub const ground_sha256 = "df0f13cc6888452249a07d014549f69624f7207bf38266068e6ebd8b866eb0cd";
};

pub const first_town = struct {
    pub const manifest_zon = @embedFile("opening/first_town/va1_town_dialogue.zon");
    pub const manifest_sha256 = "0bd29742a60ad2ca1f3dd6edf04db00747089d16660960eb3b73d9dda1e1f4b8";
    pub const content_zon = [_][]const u8{
        @embedFile("opening/first_town/va1_room0_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_2.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_3.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_4.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_5.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_6.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_7.zon"),
        @embedFile("opening/first_town/va1_room0_dialogue_8.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_2.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_3.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_4.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_5.zon"),
        @embedFile("opening/first_town/va1_room1_dialogue_6.zon"),
        @embedFile("opening/first_town/va1_room2_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room2_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room2_dialogue_2.zon"),
        @embedFile("opening/first_town/va1_room2_dialogue_3.zon"),
        @embedFile("opening/first_town/va1_room2_dialogue_4.zon"),
        @embedFile("opening/first_town/va1_room3_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room3_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room3_dialogue_2.zon"),
        @embedFile("opening/first_town/va1_room4_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room5_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room6_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room6_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room7_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room7_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room8_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room9_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room9_dialogue_1.zon"),
        @embedFile("opening/first_town/va1_room9_dialogue_2.zon"),
        @embedFile("opening/first_town/va1_room9_dialogue_3.zon"),
        @embedFile("opening/first_town/va1_room9_dialogue_4.zon"),
        @embedFile("opening/first_town/va1_room10_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room11_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room13_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room14_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room15_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room16_dialogue_0.zon"),
        @embedFile("opening/first_town/va1_room17_dialogue_0.zon"),
    };
};

pub const native_slots = struct {
    pub const slots_zon = @embedFile("opening/first_town/native_slots.zon");
    pub const slots_sha256 = "a30a7c43728a807916fdecc8f8a1ddb924d080a5017c6c8eb948cd2c0ac6e022";
};

pub const dungeon = struct {
    pub const zon = @embedFile("opening/dungeon/vaa_entry.zon");
    pub const programs_zon = @embedFile("opening/dungeon/programs.zon");
    pub const asset_sha256 = "383c42a12447909b3aa194cd5e0fbbe68118fb4c43b27b6720c99218318e3428";
    pub const programs_sha256 = "a316aae6e49fe65e1e6c20dddbccfecd0208a70afa887a977c1896cd5f4996d3";
};

pub const battles = struct {
    pub const zon = @embedFile("opening/opening_battles.zon");
    pub const asset_sha256 = "0112ad13a1126ac1c52364cdd71c3117b55d74daf19e9c3b5ca966f20b9952e2";
};

pub const party_setup = struct {
    pub const zon = @embedFile("opening/party_setup/party_operations.zon");
    pub const asset_sha256 = "2f63580c3f75d1da6812b8cea92d629ac1a0d81696b25b6b010e0900ceb12f51";
    pub const entry = struct {
        pub const zon = @embedFile("opening/party_setup/entry_resources.zon");
        pub const asset_sha256 = "246dd3fd4069887b82d87d466f90f4a4373416f551291ed7b5ee1a8ca482a0d0";
    };
};

pub const save_policy = struct {
    pub const zon = @embedFile("opening/save_policy.zon");
    pub const asset_sha256 = "fd330ce2bcdbf6c0fb3a7849bf70c64e466cefe5c15854469688bb40f43a9139";
};

pub const ledger = struct {
    pub const zon = @embedFile("opening/ledger.zon");
    pub const schema = "suikoden-opening-ledger/1";
    pub const revision = "opening.1";
    pub const ledger_sha256 = "179dba0bfd9ef4a39f4bdd72d42453f3a14f74b868817d390fb99b61c19b797b";
};
