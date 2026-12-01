//! Embedded data and digests for final campaign and ending chapters.

pub const final_travel = struct {
    pub const zon = @embedFile("final/final_travel.zon");
    pub const zon_sha256 = "f62aa897c3f7f4589260340e98fc8673380f5083b126c21c2ca8fcd252198ac3";
    pub const asset_sha256 = "5b9e82fb217a18cb2a497261ab44dd8f555efd69667e95ef13329c4c7158cc57";
};

pub const final_story = struct {
    pub const zon = @embedFile("final/final_story.zon");
    pub const zon_sha256 = "51e21da2da2e764e2b90305a19f2f399de1f02c1214084ffba8b65346cff7ee6";
    pub const asset_sha256 = "f07de314b38ed33f6aa67dd132fdf8752c839c7f3f2e757b83a0940749bf303c";
};

pub const recruitment_map = struct {
    pub const zon = @embedFile("final/recruitment_map.zon");
    pub const zon_sha256 = "17f2d5925c1a57f53110ae62a6e3eaea362bb1b4309a2405ec49bc1a4b808ce0";
    pub const asset_sha256 = "cd2b007b2255a0bd543e39024a71d4eab26a9f87b69fc726b16af20883b4ef4e";
};

pub const roster_progression = struct {
    pub const zon = @embedFile("final/roster_progression.zon");
    pub const zon_sha256 = "7915e0c097215ab7ce79cdb532ff105fc99bb8319a7b0dc33547d2cc6ee0feb2";
    pub const asset_sha256 = "1f06cbfde9bdcec9bc39105a5c70cfca15c40daacb8eaf766ebb9a0f0f677fb9";
};
