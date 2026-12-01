//! Embedded data and fixtures for packaged bundle discovery, validation, and scenarios.

pub const entry_policy_zon = @embedFile("package_host/entry_policy.zon");
pub const resources_zon = @embedFile("package_host/resources.zon");
pub const package_schema_zon = @embedFile("package_host/package_schema.zon");
pub const notice_text = @embedFile("package_host/NOTICE.txt");

pub const scenarios = struct {
    pub const scenarios_zon = @embedFile("package_host/scenarios.zon");
    pub const human_review_zon = @embedFile("package_host/human_review.zon");
    pub const scenarios_sha256 = "94011ec2321c17d26216fbfb4a73fc117a31616b2888ff77a88a5b2155ffaf74";
    pub const human_review_sha256 = "3fba22ee58ffb2359da5eff8ca9a584429ca38446f101174b79c74920adeda44";
    pub const schema = "suikoden-scenario-deck/1";
    pub const revision = "scenarios.1";
};
