const std = @import("std");
const battle = @import("battle");
const journey = @import("journey");
const journey_content = @import("journey_content");
const journey_boot = @import("journey_boot");
const party_content = @import("party_content");

pub const CanonicalHarness = struct {
    allocator: std.mem.Allocator,
    bundle: journey_content.Bundle,
    party: party_content.Content,
    seed: journey_boot.ParsedSeed,

    pub fn load(allocator: std.mem.Allocator, io: std.Io) !CanonicalHarness {
        const candidate = std.testing.environ.getAlloc(allocator, "SUIKODEN_TEST_CANONICAL_PACKAGE") catch |err| switch (err) {
            error.EnvironmentVariableMissing => null,
            else => return err,
        };
        defer if (candidate) |path| allocator.free(path);
        var dir = try std.Io.Dir.cwd().openDir(io, candidate orelse "../kit/work/build/canonical", .{});
        defer dir.close(io);
        var diag: journey_content.Diagnostic = .{};
        var bundle = journey_content.Bundle.load(allocator, io, dir, &diag) catch |err| {
            std.debug.print("Bundle load failed at {s}: {s}\n", .{ diag.path, @errorName(err) });
            return err;
        };
        errdefer bundle.deinit();
        var pdiag: party_content.Diagnostic = .{};
        var party = (try party_content.load(allocator, io, dir, true, &pdiag)).?;
        errdefer party.deinit();
        const seed = try journey_boot.loadSeed(allocator, io, dir, bundle.package);
        return .{ .allocator = allocator, .bundle = bundle, .party = party, .seed = seed };
    }

    pub fn deinit(self: *CanonicalHarness) void {
        self.seed.deinit();
        self.party.deinit();
        self.bundle.deinit();
    }

    pub fn newState(self: *CanonicalHarness, members: *[battle.Party.roster_capacity]battle.Member) !journey.State {
        var boot = self.bootFor(members);
        return boot.newState();
    }

    pub fn bootFor(self: *CanonicalHarness, members: *[battle.Party.roster_capacity]battle.Member) journey_boot.Boot {
        return .{
            .allocator = self.allocator,
            .path = @constCast(""),
            .save_path = null,
            .bundle = self.bundle,
            .party = self.party,
            .seed = self.seed,
            .members = members,
            .state = undefined,
        };
    }
};
