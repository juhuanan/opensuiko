//! Drives one qualified portable read through the same field pump and stage
//! buffers as the original A1F. No native code, CD timing or party effects.
const std = @import("std");
const field = @import("field");
const vm_type = @import("s2_event_runtime");
const stage = @import("s2_stage_exchange");
const notice = @import("s2_party_in_worker");
const start = @import("s2_start_party");
const roster = @import("s2_roster");

/// Private PARTYIN constructor projection. These are worker-local snapshots,
/// not campaign members, a redeemed PLAY read, or an accepted party change.
const PartySource = struct { seed: *const start.Packet, identities: *const roster.Packet };
const PartyInput = struct {
    vm: *const vm_type.State,
    session: *const stage.Session,
    visit: u64,
    read_issue: u64,
    call: @FieldType(stage.NormalizedProgram, "call"),
    caller: u8,
    source: *const roster.Bank,
    cold_identity: *const start.Actor,
    slots: [8]u8,
    // +72 .. +77 and +120 .. +121: compact in physical slot order.
    active: [6]u8 = @splat(0),
    guests: [2]u8 = @splat(0),
    mode: u8,
    role: u8,
    cid: u8,
};
const Party = struct { input: PartyInput, worker: notice.Worker };
const Entry = struct { input: PartyInput, phase: enum { requested_38, prepared_39 } };

const Next = struct { visit: u64, room: []const u8, sample: stage.Sample };
const empty = stage.Address{ .region = 0xff, .area = 0xff };
pub const Driver = struct {
    package: *const stage.Package,
    next: ?Next,
    session: ?stage.Session = null,
    bound_host: ?*const Driver = null,
    party_source: ?PartySource = null,
    party: ?Party = null,
    party_entry: ?Entry = null,
    party_block: ?anyerror = null,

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
        if (self.bound_host) |owner| if (owner != self) return error.WrongS2ProgramVisit;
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
        self.party = null;
        self.party_entry = null;
        self.party_block = null;
        self.bound_host = self;
        self.session = try stage.Session.openWithPrograms(self.package.graph, geometry, .{ .region = room.region, .area = room.area }, room.scene_index, vm.room_visit, sample, vm);
        return self.interface();
    }
    fn interface(self: *Driver) vm_type.StagePort {
        return .{ .owner = self, .drive = drive, .ready = ready, .invalidate = invalidate, .scratch = scratchStage };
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
    // Only a presently published portable FAMILY in the selected bank can
    // lend an issue. A bank number, stale previous read or cached pair cannot.
    fn scratchStage(raw: *anyopaque, vm: *const vm_type.State, call: @FieldType(stage.NormalizedProgram, "call")) ?vm_type.ScratchStage {
        const self = instance(raw);
        if (self.party_source == null or self.bound_host != self or !ready(raw, vm)) return null;
        const s = if (self.session) |*v| v else return null;
        const reg = s.modules orelse return null;
        if (reg.at(s.room_id, call.event, call.pc) != call or reg.party_in == null) return null;
        const bank = call.bank() catch return null;
        const pubn = s.banks[bank].content orelse return null;
        const read = pubn.read;
        const r = read.module orelse return null;
        if (pubn.returned != .normalized or read.owner != s or read.visit != s.visit or read.bank != bank or
            read.address.region != 13 or read.address.area != r.selector or s.banks[bank].observed == null or
            !std.meta.eql(s.banks[bank].observed.?, read.address) or reg.resource(r.selector) != r or
            !reg.party_in.?.workers[bank].matches(r)) return null;
        return .{ .owner = s, .visit = s.visit, .read = read.issue, .revision = s.serial };
    }
    fn invalidate(raw: *anyopaque, vm: *const vm_type.State) void {
        const self = instance(raw);
        if (self.session) |*s| if (s.program_vm == vm and s.visit == vm.room_visit) self.revoke();
    }
    pub fn revoke(self: *Driver) void {
        self.next = null;
        if (self.party != null or self.party_entry != null) self.party_block = error.StaleS2PartyInWorker;
        self.party = null;
        self.party_entry = null;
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
    /// Constructor input must come from the actually selected normalized
    /// A1F publication and the *still suspended* A46, not just a bank ID.
    /// Physical guest slots cannot be inferred from Journey formationOrder.
    fn partyInput(self: *const Driver, vm: *const vm_type.State, projected: ?[8]u8, program: stage.NormalizedProgram, cid: u8, role: u8) !PartyInput {
        const resources = self.party_source orelse return error.UnboundS2PartyInIdentity;
        const slots = vm.party_origin_slots orelse return error.UnobservedS2PartyInSlots;
        const shared = projected orelse return error.UnobservedS2PartyInSlots;
        if (!std.mem.eql(u8, slots[0..6], shared[0..6])) return error.StaleS2PartyInSlots;
        // The native duplicate branch can erase and compact *before* the
        // notice. A future mutating owner must handle it, not this prefix.
        if (std.mem.indexOfScalar(u8, &slots, cid) != null) return error.UnboundS2PartyInRemoval;
        const source = resources.identities.bank(.active, cid) orelse return error.UnboundS2PartyInIdentity;
        const identity = resources.seed.actor(cid) orelse return error.UnboundS2PartyInIdentity;
        const read = program.publication.read;
        const stage_stamp = vm_type.ScratchStage{ .owner = read.owner, .visit = read.visit, .read = read.issue, .revision = self.session.?.serial };
        const fi = vm.program_caller orelse return error.WrongS2PartyInIssuer;
        if (!vm.partyArgsOwned(program.call, stage_stamp, fi)) return error.UnobservedS2PartyInArguments;
        var result = PartyInput{
            .vm = vm,
            .session = read.owner,
            .visit = read.visit,
            .read_issue = read.issue,
            .call = program.call,
            .caller = fi,
            .source = source,
            .cold_identity = identity,
            .slots = slots,
            .mode = 1,
            .role = role,
            .cid = cid,
        };
        var n: usize = 0;
        for (slots[0..6]) |id| if (id != 0) {
            result.active[n] = id;
            n += 1;
        };
        // 80074468(0) returns occupied active entries (not weighted size).
        // PARTYIN +0570..7C rewrites constructor mode if that count is >=3.
        if (n >= 3) result.mode = 0;
        n = 0;
        for (slots[6..]) |id| if (id != 0) {
            result.guests[n] = id;
            n += 1;
        };
        return result;
    }

    fn pollParty(self: *Driver, vm: *vm_type.State, projected: ?[8]u8) !void {
        const program = try self.publishedFor(vm);
        const packet = if (vm.packet.program_calls.?.party_in) |*p| p else return error.UnboundS2PartyInSource;
        const intent = try packet.forProgram(program.call, program.resource, program.image, vm.program_args);
        const input = try self.partyInput(vm, projected, program, intent.cid, intent.worker.role);
        if (self.party) |*p| {
            if (!std.meta.eql(input, p.input) or !std.meta.eql(intent, p.worker.intent)) return error.StaleS2PartyInWorker;
            // Recheck ownership before every actual field pump, even at the
            // blocker. Rendering the result never advances this window.
            p.worker.tickWithName(if (p.worker.phase == .state2 and p.worker.window.phase == .open)
                vm.currentName(p.input.cid)
            else
                null);
        } else if (self.party_entry) |*entry| {
            if (!std.meta.eql(input, entry.input)) return error.StaleS2PartyInWorker;
            switch (entry.phase) {
                // SLUS 8006B82C[38] -> 800917A4, stores 39 and invokes
                // the nonblocking presentation prehook. This port phase
                // does not claim native VRAM teardown or a completed fade.
                .requested_38 => entry.phase = .prepared_39,
                // Next manager call: 800917AC..C4 initializes the worker.
                .prepared_39 => self.party = .{ .input = input, .worker = try notice.Worker.init(intent) },
            }
        } else {
            self.party_entry = .{ .input = input, .phase = .requested_38 };
        }
    }

    pub fn tickParty(self: *Driver, vm: *vm_type.State, projected: ?[8]u8) void {
        if (self.party_source == null or self.party_block != null or vm.pendingProgram() == null) return;
        const s = if (self.session) |*live| live else return;
        if (self.bound_host != self or s.program_vm != vm or vm.room_visit != s.visit) return;
        self.pollParty(vm, projected) catch |e| {
            self.party_block = e;
            // Unhandled constructor or lost provenance: never recycle a
            // BOOT snapshot for a subsequently selected callback.
            vm.invalidatePartyOrigin();
        };
    }

    pub fn partyView(self: *const Driver, vm: *const vm_type.State, projected: ?[8]u8) ?notice.View {
        const p = if (self.party) |*v| v else return null;
        if (self.bound_host != self or self.party_block != null) return null;
        const prog = self.publishedFor(vm) catch return null;
        const packet = if (vm.packet.program_calls.?.party_in) |*v| v else return null;
        const intent = packet.forProgram(prog.call, prog.resource, prog.image, vm.program_args) catch return null;
        const input = self.partyInput(vm, projected, prog, intent.cid, intent.worker.role) catch return null;
        return if (std.meta.eql(p.input, input) and std.meta.eql(p.worker.intent, intent)) p.worker.view() else null;
    }

    pub fn publishedFor(self: *const Driver, vm: *const vm_type.State) !stage.NormalizedProgram {
        const s = if (self.session) |*v| v else return error.MissingS2StageHost;
        return s.normalizedForCall(vm, self.package);
    }
};
