//! Shared native catalogues for headless combat integration tests.

const std = @import("std");

const combat = @import("combat_systems");
const poses_mod = combat.poses;
const effects_mod = combat.effects;
const camera_mod = combat.camera;
const zon_load = @import("zon_load");
const dialogue_mod = combat.dialogue;
const menu_mod = combat.menu;
const audio_mod = combat.audio;
const streams_mod = combat.streams;

/// One scene-sink receipt.  The host never invents a true acknowledgement: a
/// pending modelled request leaves `receipts` at zero.
pub const AudioSink = struct {
    receipts: u32 = 0,
    last_batch: u64 = 0,
    last_origin: u16 = 0,

    fn acknowledge(context: *anyopaque, batch: u64, origin: u16) anyerror!void {
        const self: *AudioSink = @ptrCast(@alignCast(context));
        self.receipts += 1;
        self.last_batch = batch;
        self.last_origin = origin;
    }

    pub fn sink(self: *AudioSink) audio_mod.SceneSink {
        return .{ .context = self, .acknowledge_fn = acknowledge };
    }
};

pub const Fixture = struct {
    allocator: std.mem.Allocator,
    poses: poses_mod.Catalogue,
    effects: zon_load.Parsed(effects_mod.Packet),
    camera: zon_load.Parsed(camera_mod.Packet),
    dialogue: zon_load.Parsed(dialogue_mod.model.Pipeline),
    menus: menu_mod.vocabulary.Opened,
    audio_content: audio_mod.plan.Asset,
    streams: streams_mod.Opened,
    audio_trace: audio_mod.trace.Trace = .{},
    audio_sink: AudioSink = .{},

    pub fn init(allocator: std.mem.Allocator) !*Fixture {
        const self = try allocator.create(Fixture);
        errdefer allocator.destroy(self);
        self.allocator = allocator;
        self.audio_trace = .{};
        self.audio_sink = .{};
        self.poses = try poses_mod.Catalogue.load(allocator, @import("combat_systems_data").pose_families.zon);
        errdefer self.poses.deinit();
        self.effects = try effects_mod.loadAsset(allocator);
        errdefer self.effects.deinit();
        self.camera = try camera_mod.load(allocator);
        errdefer self.camera.deinit();
        self.dialogue = try dialogue_mod.load(allocator);
        errdefer self.dialogue.deinit();
        self.menus = try menu_mod.loadAsset(allocator);
        errdefer self.menus.deinit();
        self.audio_content = try audio_mod.plan.open(allocator, @import("combat_systems_data").audio_integration.zon);
        errdefer self.audio_content.deinit();
        self.streams = try streams_mod.open(allocator, @import("combat_systems_data").streams.zon);
        errdefer self.streams.deinit();
        return self;
    }

    pub fn deinit(self: *Fixture) void {
        self.streams.deinit();
        self.audio_content.deinit();
        self.menus.deinit();
        self.dialogue.deinit();
        self.camera.deinit();
        self.effects.deinit();
        self.poses.deinit();
        self.allocator.destroy(self);
    }

    pub fn poseReason(self: *const Fixture, actor_id: []const u8, family: poses_mod.Family) ?[]const u8 {
        const binding = self.poses.bindingFor(actor_id, family) orelse return "unknown_binding";
        return binding.reason;
    }

    pub fn beginDialogue(self: *const Fixture, scene_index: u8) !dialogue_mod.host.Host {
        var sha: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&sha, dialogue_mod.asset.source_sha256);
        return dialogue_mod.host.Host.init(&self.dialogue.value, scene_index, sha);
    }

    pub fn battleCommandRows(self: *const Fixture, enabled: []const bool, out: []menu_mod.model.Row) ![]menu_mod.model.Row {
        return menu_mod.adapter.serviceRows(self.menus.packet(), "battle_commands", enabled, out);
    }

    /// The audio request planner is candidate-only in this campaign, so the host
    /// binds `audio_mod.Unbound`: every modelled request stays pending and the scene
    /// is never acknowledged by a substitute.  A no-device port is a waiver,
    /// not a world stop.
    pub fn audioHost(self: *Fixture, port: audio_mod.Port) audio_mod.Host(audio_mod.Unbound) {
        return audio_mod.Host(audio_mod.Unbound).init(self.audio_content.content(), audio_mod.Unbound{}, port, &self.audio_trace, self.audio_sink.sink());
    }

    pub fn streamBlocker(self: *const Fixture, id: []const u8) ?[]const u8 {
        for (self.streams.asset().blocked) |row| {
            if (std.mem.eql(u8, row.id, id)) return row.reason;
        }
        return null;
    }
};

pub fn restoreDialogue(host: *const Fixture, snapshot: dialogue_mod.host.Host.Snapshot) !dialogue_mod.host.Host {
    var dialog = try host.beginDialogue(snapshot.scene_index);
    try dialog.restore(&host.dialogue.value, snapshot);
    return dialog;
}
