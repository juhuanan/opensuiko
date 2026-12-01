//! Embedded data and digests for campaign policies.

pub const party_actions = struct {
    pub const zon = @embedFile("campaign_policies/ordinary_party_actions.zon");
    pub const asset_sha256 = "e5970076a64d4e1dd320a62e1dc7e96389cd3066910ec3261d3724590cbedcb4";
    pub const canonical_sha256 = "cb07915d893a53fdeedd434248c5091854e7504f48472e518700b6f6f3a05efe";
    pub const party_actions_asset_sha256 = "9762265f75efcfdbb7b6db3c1aa9ae056a4462b380f851ca83513ae7624f218d";
    pub const sprite_residency_manifest_sha256 = "2599058d4581f3b5349027d16be34077460d4f2735558462ac893baea1cea38f";
    pub const sprite_residency_proof_sha256 = "d7f81f6c4d99b7528323370d3c4a2766b27e90a8a9ee505f46dcde0111438b85";
    pub const sprite_residency_asset_sha256 = "2599058d4581f3b5349027d16be34077460d4f2735558462ac893baea1cea38f";
};

pub const enemy_policy = struct {
    pub const enemy_policy_zon = @embedFile("campaign_policies/enemy_policy.zon");
    pub const conformance_vectors_zon = @embedFile("campaign_policies/enemy_policy_vectors.zon");
};

pub const item_ledger = struct {
    pub const zon = @embedFile("campaign_policies/item_shared_ledger.zon");
};

pub const encounter_domains = struct {
    pub const domains_zon = @embedFile("campaign_policies/encounter_domains.zon");
    pub const vectors_zon = @embedFile("campaign_policies/encounter_vectors.zon");
};

pub const mode_result_host = struct {
    pub const mode_result_host_zon = @embedFile("campaign_policies/mode_result_host.zon");
    pub const conformance_vectors_zon = @embedFile("campaign_policies/mode_result_vectors.zon");
};

pub const control_draws = struct {
    pub const control_contract_zon = @embedFile("campaign_policies/control_contract.zon");
    pub const logical_draws_zon = @embedFile("campaign_policies/logical_draws.zon");
    pub const control_contract_file_sha256 = "97b4064b9ebb7ef0bc6c34717b835ecac235aea593cc229706cc574bb3a05a80";
    pub const control_contract_canonical_sha256 = "44dd9854d172e56f81820e411bcb72e05b6ab2bf3dd27c0675ad22b7c24dc159";
    pub const logical_draws_file_sha256 = "7febe23be53c0ba9d47d39ea9cafce1a0d3de941010f4a568ce7f7e9e8a9100d";
    pub const logical_draws_canonical_sha256 = "eb73aafbe4621bd4cc73509afee7df18ffdcf7eefe40579aac475050037543ff";
};
