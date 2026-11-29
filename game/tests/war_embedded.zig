const std = @import("std");
const war = @import("war");
const content = @import("war_content");

test "embedded war rules and presentation validate and agree on scenario ordering" {
    const allocator = std.testing.allocator;
    const rules = try war.load(allocator, @import("war_scenarios_data").json);
    defer rules.deinit();
    const manifest = try content.load(allocator, @import("war_manifest_data").json);
    defer manifest.deinit();

    try std.testing.expectEqual(@as(usize, 9), rules.value.scenarios.len);
    try std.testing.expectEqual(rules.value.scenarios.len, manifest.value.scenarios.len);
    for (rules.value.scenarios, manifest.value.scenarios) |scenario, visuals| {
        try std.testing.expectEqualStrings(scenario.id, visuals.id);
        _ = try content.map(visuals, .battlefield);
        _ = try content.map(visuals, .sky);
    }
    _ = try content.resource(manifest.value.audio.header);
    _ = try content.resource(manifest.value.audio.body);
}
