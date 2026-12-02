pub const Witness = struct {
    zon_sha256: []const u8,
    historical_sha256: []const u8,
};

const Provenance = struct {
    schema_version: u32,
    item_admission: Witness,
    magic_catalogue: Witness,
    battle_report_catalogue: Witness,
    spell_rules: struct {
        commit: []const u8,
        contract_sha256: []const u8,
        targeting_sha256: []const u8,
    },
};

pub const sources: Provenance = @import("compiler_provenance.zon");

comptime {
    if (sources.schema_version != 1) @compileError("Unsupported compiler provenance version");
    for (.{ sources.item_admission, sources.magic_catalogue, sources.battle_report_catalogue }) |witness| {
        if (witness.zon_sha256.len != 64 or witness.historical_sha256.len != 64)
            @compileError("Invalid compiler provenance SHA-256 length");
    }
}
