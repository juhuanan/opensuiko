//! Drives one qualified portable read through the same field pump and stage
//! buffers as the original A1F. No native code, CD timing or party effects.
const std = @import("std");
const field = @import("field");
const vm_type = @import("s2_event_runtime");
const stage = @import("s2_stage_exchange");

const Next = struct { visit: u64, room: []const u8, sample: stage.Sample };
const empty = stage.Address{ .region = 0xff, .area = 0xff };
pub const Driver = struct {
    package: *const stage.Package,
    next: ?Next,
    session: ?stage.Session = null,

    /// Only the authenticated, settled NA cold field. 800904DC..F4 seeds
    /// FF/FF in both pairs, but then 80090690..90748 loads the lower *field*
    /// before the first ordinary event. This is not an arbitrary room reset.
    pub fn cold(package: *const stage.Package, vm: *const vm_type.State) !Driver {
        const room = vm.current_room orelse return error.MissingS2StageRoom;
        const original = stage.Address{ .region = room.region, .area = room.area };
        if (vm.packet != package.events or vm.room_visit != 1 or original.region != 0 or original.area != 0 or room.scene_index != 0)
            return error.UnboundS2ColdStage;
        return .{ .package = package, .next = .{
            .visit = vm.room_visit,
            .room = room.room_id,
            .sample = .{ .banks = .{ original, empty }, .complete = true },
        } };
    }

    /// A State may be returned/moved before its first frame. Borrow only in
    /// the actual pump; don't retain pointers into a temporary Boot State.
    pub fn port(self: *Driver, geometry: *const field.Package, vm: *const vm_type.State) !vm_type.StagePort {
        if (self.package.events != vm.packet) return error.WrongS2ProgramPackage;
        const room = vm.current_room orelse return error.MissingS2StageRoom;
        if (self.session) |*s| {
            if (s.program_vm != vm or s.geometry != geometry) return error.WrongS2ProgramVisit;
            if (s.visit == vm.room_visit and std.mem.eql(u8, s.room_id, room.room_id)) return self.interface();
        }
        var sample = stage.Sample{};
        if (self.next) |n| {
            if (n.visit == vm.room_visit and std.mem.eql(u8, n.room, room.room_id)) sample = n.sample;
        }
        self.next = null;
        self.session = try stage.Session.openWithPrograms(self.package.graph, geometry, .{ .region = room.region, .area = room.area }, room.scene_index, vm.room_visit, sample, vm);
        return self.interface();
    }
    fn interface(self: *Driver) vm_type.StagePort {
        return .{ .owner = self, .drive = drive, .ready = ready, .invalidate = invalidate };
    }

    /// Native A0C changes the logical scene, not the area overlay. Carry
    /// known *pairs* through that precise normal handoff, never republish a
    /// previous visit's material. Restore, cross-area transitions and lost
    /// owners have unknown pairs; unknown is not FF/FF.
    pub fn sameOverlay(self: *Driver, vm: *const vm_type.State, to: []const u8) void {
        const s = if (self.session) |*v| v else return;
        const target = self.package.events.findRoom(to) orelse return;
        if (s.program_vm != vm or s.visit != vm.room_visit or s.pending != null or s.transfer != null or
            target.region != s.origin.region or target.area != s.origin.area or vm.room_visit == std.math.maxInt(u64)) return;
        self.next = .{ .visit = vm.room_visit + 1, .room = target.room_id, .sample = .{ .banks = .{ s.banks[0].observed, s.banks[1].observed }, .complete = s.complete } };
    }

    fn instance(raw: *anyopaque) *Driver {
        return @ptrCast(@alignCast(raw));
    }
    fn ready(raw: *anyopaque, vm: *const vm_type.State) bool {
        const self = instance(raw);
        const s = if (self.session) |*v| v else return false;
        return self.package.events == vm.packet and s.program_vm == vm and s.visit == vm.room_visit and s.complete == true and s.pending == null;
    }
    fn invalidate(raw: *anyopaque, vm: *const vm_type.State) void {
        const self = instance(raw);
        if (self.session) |*s| if (s.program_vm == vm and s.visit == vm.room_visit) self.revoke();
    }
    pub fn revoke(self: *Driver) void {
        self.next = null;
        if (self.session) |*s| if (s.complete != null or s.banks[0].observed != null or s.banks[1].observed != null or s.pending != null) {
            s.observeExternal(.{}) catch {
                self.session = null;
            };
        };
    }
    fn drive(raw: *anyopaque, vm: *const vm_type.State, fi: u8, pc: usize, args: [3]u8, prior: ?vm_type.StageToken) vm_type.StageStep {
        return instance(raw).instruction(vm, fi, pc, args, prior) catch |e| .{ .held = e };
    }
    fn instruction(self: *Driver, vm: *const vm_type.State, fi: u8, pc: usize, args: [3]u8, prior: ?vm_type.StageToken) !vm_type.StageStep {
        const s = if (self.session) |*v| v else return error.MissingS2StageHost;
        const room = vm.current_room orelse return error.MissingS2StageRoom;
        if (s.program_vm != vm or s.visit != vm.room_visit or self.package.events != vm.packet or fi >= vm.fibers.len or
            !std.mem.eql(u8, s.room_id, room.room_id) or pc > std.math.maxInt(u32)) return error.WrongS2StageIssuer;
        const f = &vm.fibers[fi];
        if (!f.active or f.pc != pc or f.event_index >= room.events.len or
            !std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex)) return error.WrongS2StageSite;
        const site = stage.Site{ .origin = s.origin, .logical = s.logical, .event = f.event_index, .pc = @intCast(pc) };
        const action = s.packet.entry(s.origin, s.logical, site.event, site.pc) orelse return error.WrongS2StageSite;
        const ins = [_]u8{ 0x1f, args[0], args[1], args[2] };
        if (!std.mem.eql(u8, action.instruction_hex, &std.fmt.bytesToHex(ins, .lower))) return error.WrongS2StageSite;
        if (prior) |t| {
            if (t.owner != @as(*const anyopaque, s) or t.visit != s.visit or t.event != site.event or t.fiber != fi or t.pc != pc or t.issue == 0 or t.issue > s.serial)
                return error.WrongS2StageIssuer;
            if (s.complete == null) return error.UnobservedS2StageBank;
            // Another real A1F may supersede this job, even across banks;
            // the original issuer passes without publishing the other read.
            if (s.pending) |p| if (p.read.issue == t.issue) {
                return switch (try s.resumeStage(p.read, site, fi)) {
                    .waiting => .{ .wait = t },
                    .superseded, .published => .advance,
                };
            };
            return .advance;
        }
        // A sampled cache hit is enough for A1F to pass, even if it has no
        // portable bytes. It does not give A46 a program/worker certificate.
        return switch (try s.submit(site, fi)) {
            .awaiting => |r| .{ .wait = .{ .owner = s, .visit = s.visit, .issue = r.issue, .fiber = fi, .event = f.event_index, .pc = pc } },
            .cached, .unknown_cache => .advance,
        };
    }

    /// Normal Journey services the one surviving request after the VM tick.
    /// Unsupported material remains pending; a parallel fiber can supersede
    /// it. Returned setup stays private to that read until issuer re-entry.
    pub fn receive(self: *Driver, vm: *const vm_type.State) !void {
        const s = if (self.session) |*v| v else return;
        if (s.program_vm != vm or s.visit != vm.room_visit) return error.WrongS2ProgramVisit;
        const p = s.pending orelse return;
        if (p.returned != .none) return;
        const resource = p.read.module orelse return;
        const family = resource.family orelse return;
        if (p.read.bank != family.bank) return;
        try s.packageReturned(p.read, self.package);
    }
    pub fn publishedFor(self: *const Driver, vm: *const vm_type.State) !stage.NormalizedProgram {
        const s = if (self.session) |*v| v else return error.MissingS2StageHost;
        return s.normalizedForCall(vm, self.package);
    }
};
