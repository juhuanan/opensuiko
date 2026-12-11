//! Source-bound observations of the US field stage controller, not a CD clock,
//! event scheduler, or movement owner. Only an admitted native callback may
//! supply a site/phase. Nothing here executes a root, moves a player, clears
//! flags, acknowledges an external allocator, or asserts game reachability.
const std = @import("std");
const graph = @import("s2_campaign_graph");
const field = @import("field");
const calls = @import("s2_program_args").calls;
const event_vm = @import("s2_event_runtime");
pub const Address = graph.Address;
pub const Site = graph.paths.Site;
const empty = Address{ .region = 0xff, .area = 0xff };
/// Native manager's +5/+6, +7/+8 and +0B. Unknown is not empty or complete.
/// A matching raw tuple alone never certifies that the target is resident.
pub const Sample = struct {
    banks: [2]?Address = .{ null, null },
    complete: ?bool = null,
};
pub const Read = struct {
    owner: *const Session,
    visit: u64,
    issue: u64,
    fiber: u8,
    site: Site,
    bank: u1,
    address: Address,
    target: ?*const graph.Area,
    module: ?*const calls.Resource = null,
};
/// These are disjoint facts: the original optical bytes were checked, OR
/// a bounded portable resource was actually transferred from the package.
pub const Return = union(enum) { none, original, normalized: calls.material.Image };
pub const Published = struct { read: Read, returned: Return };
pub const Package = struct {
    graph: *const graph.Packet,
    events: *const event_vm.Packet,
    volume: calls.material.Volume,
};
pub const NormalizedProgram = struct { call: *const calls.Call, resource: *const calls.Resource, image: calls.material.Image, publication: Published };
/// A published resident image and its source-defined entrypoints. No
/// constructor ran, no worker or handle was observed live, and this
/// certificate does not guarantee that the sampled buffer remains resident.
pub const ProgramObservation = struct {
    publication: Published,
    call: *const calls.Call,
    resource: *const calls.Resource,
    source: calls.PartyProgram,
};
pub const Submit = union(enum) { awaiting: Read, cached: Published, unknown_cache };
pub const Resume = enum { waiting, superseded, published };
const Bank = struct { observed: ?Address = null, content: ?Published = null };
pub const Ticket = struct { owner: *const Session, visit: u64, issue: u64, fiber: u8, site: Site, bank: u1 };
const Transfer = struct { ticket: Ticket, phase: enum { waiting, prephase, final_sample } = .waiting, compared: ?Published = null };
pub const Observation = struct {
    ticket: Ticket,
    publication: Published,
    binding: graph.Binding,
    /// Describes the original temp-20 rule; no flag is written here.
    clears_temp20: bool,
};

pub const Session = struct {
    packet: *const graph.Packet,
    geometry: *const field.Package,
    origin: Address,
    logical: u8,
    visit: u64,
    room_id: []const u8,
    program_vm: ?*const event_vm.State = null,
    modules: ?*const calls.Registry = null,
    serial: u64 = 0,
    banks: [2]Bank = @splat(.{}),
    complete: ?bool = null,
    pending: ?struct { read: Read, returned: Return = .none } = null,
    transfer: ?Transfer = null,
    retained_final: ?Observation = null,

    /// The caller owns a stable session address and a unique nonzero visit
    /// token. Do not recycle a visit token when reconstructing at that address.
    pub fn open(p: *const graph.Packet, geometry: *const field.Package, origin: Address, logical: u8, visit: u64, observed: Sample) !Session {
        return openScoped(p, geometry, origin, logical, visit, observed, null);
    }
    /// Borrow the already validated event packet and one stable VM visit.
    /// The same Bundle's site pointers recur across visits and VM instances.
    pub fn openWithPrograms(p: *const graph.Packet, geometry: *const field.Package, origin: Address, logical: u8, visit: u64, observed: Sample, vm: *const event_vm.State) !Session {
        var self = try openScoped(p, geometry, origin, logical, visit, observed, vm);
        const registry = if (vm.packet.program_calls) |*r| r else return error.UnboundS2ProgramRegistry;
        self.modules = registry;
        try self.checkProgramScope(vm);
        return self;
    }
    fn openScoped(p: *const graph.Packet, geometry: *const field.Package, origin: Address, logical: u8, visit: u64, observed: Sample, vm: ?*const event_vm.State) !Session {
        if (p.stage_paths == null) return error.MissingS2StagePaths;
        if (visit == 0) return error.MissingS2StageVisit;
        const area = p.find(origin) orelse return error.UnpublishedS2StageOrigin;
        if (!area.registered) return error.UnpublishedS2StageOrigin;
        const room = for (area.scenes) |sc| {
            if (sc.logical == logical) break sc.room_id;
        } else null;
        const room_id = room orelse return error.UnpublishedS2StageOrigin;
        if (geometry.roomIndex(room_id) == null) return error.UnpublishedS2StageOrigin;
        var self = Session{ .packet = p, .geometry = geometry, .origin = origin, .logical = logical, .visit = visit, .room_id = room_id, .program_vm = vm };
        try self.observeExternal(observed);
        return self;
    }
    fn next(self: *Session) !u64 {
        self.serial = std.math.add(u64, self.serial, 1) catch return error.ExhaustedS2StageGeneration;
        return self.serial;
    }
    /// An external caller (including native A69, room/reload and battle
    /// scratch) may have reused the same physical banks. No unverified
    /// address, or new owner with the same address, inherits a certificate.
    pub fn observeExternal(self: *Session, sample: Sample) !void {
        for (sample.banks) |v| if (v) |x| {
            if ((x.region == 0xff) != (x.area == 0xff)) return error.InvalidS2CacheObservation;
        };
        _ = try self.next();
        self.complete = sample.complete;
        self.pending = null;
        self.transfer = null;
        self.retained_final = null;
        for (&self.banks, sample.banks) |*b, v| b.* = .{ .observed = v };
    }
    fn action(self: *const Session, s: Site, fiber: u8) !*const graph.Action {
        if (fiber >= 35 or !std.meta.eql(s.origin, self.origin) or s.logical != self.logical) return error.WrongS2StageSite;
        return self.packet.entry(s.origin, s.logical, s.event, s.pc) orelse error.WrongS2StageSite;
    }
    /// A1F phase 0. Cache comparison comes BEFORE the global completion
    /// test. On a miss only the chosen physical bank is invalidated; the
    /// new issue supersedes the single pending request, even across banks.
    pub fn submit(self: *Session, s: Site, fiber: u8) !Submit {
        if (self.program_vm) |vm| try self.checkProgramScope(vm);
        const result = try (try self.action(s, fiber)).source(s.origin);
        if (result != .stage) return error.WrongS2StageSite;
        const source = result.stage;
        if (self.transfer) |tx| if (tx.ticket.fiber == fiber) return error.AwaitingS2TransferIssuer;
        if (self.pending) |pending| if (pending.read.fiber == fiber and std.meta.eql(pending.read.site, s)) return .{ .awaiting = pending.read };
        const b = &self.banks[source.bank];
        const address = b.observed orelse return error.UnobservedS2StageBank;
        if (std.meta.eql(address, source.target)) {
            if (b.content) |v| return .{ .cached = v };
            return .unknown_cache;
        }
        const row = self.packet.find(source.target);
        const module = if (source.target.region == 13) if (self.modules) |registry| registry.resource(source.target.area) else null else null;
        const issue = try self.next();
        const req = Read{ .owner = self, .visit = self.visit, .issue = issue, .fiber = fiber, .site = s, .bank = source.bank, .address = source.target, .target = if (module == null and row != null and row.?.registered) row else null, .module = module };
        b.* = .{ .observed = empty };
        self.complete = false;
        self.pending = .{ .read = req };
        return .{ .awaiting = req };
    }
    fn sameRead(self: *const Session, req: Read) bool {
        const active = self.pending orelse return false;
        return req.owner == self and req.visit == self.visit and std.meta.eql(active.read, req);
    }
    /// Strict original-resource return bridge for an externally observed
    /// successful read. Size, physical disc address and all returned bytes
    /// must match this exact request's registered source extent; a timer or
    /// a package's area name is not a receipt. No original bytes are kept.
    pub fn originalReturned(self: *Session, req: Read, lba: u32, data: []const u8) !void {
        if (!self.sameRead(req) or self.pending.?.returned != .none) return error.StaleS2StageRead;
        if (req.module) |module| {
            try self.checkProgramScope(self.program_vm orelse return error.WrongS2ProgramVisit);
            const registry = self.modules orelse return error.UnboundS2StageMaterial;
            if (req.target != null or req.address.region != 13 or registry.resource(req.address.area) != module) return error.UnboundS2StageMaterial;
            if (!module.verifiedBytes(lba, data)) return error.WrongS2StageExtent;
        } else {
            const dest = req.target orelse return error.UnboundS2StageMaterial;
            if (dest.lba != lba or dest.bytes != data.len or !std.mem.eql(u8, dest.sha256, &graph.sha(data))) return error.WrongS2StageExtent;
        }
        self.pending.?.returned = .original;
    }

    /// Copy the independently decoded setup data for this very request.
    /// This does NOT attest any executable bytes, resident native worker,
    /// native I/O timing or successful callback. Publication remains A1F's.
    pub fn packageReturned(self: *Session, req: Read, p: *const Package) !void {
        if (!self.sameRead(req) or self.pending.?.returned != .none) return error.StaleS2StageRead;
        const vm = self.program_vm orelse return error.WrongS2ProgramVisit;
        try self.checkProgramScope(vm);
        if (p.events != vm.packet or p.graph != self.packet) return error.WrongS2ProgramPackage;
        const registry = self.modules orelse return error.UnboundS2StageMaterial;
        const resource = req.module orelse return error.UnboundS2StageMaterial;
        if (req.target != null or req.address.region != 13 or registry.resource(req.address.area) != resource) return error.UnboundS2StageMaterial;
        const image = try p.volume.read(resource);
        if (image.bank != req.bank) return error.UnboundS2ProgramFamily;
        self.pending.?.returned = .{ .normalized = image };
    }
    /// A1F phase 1. Superseded fibers pass the instruction WITHOUT writing
    /// any bank. A real return is published only by this same event resume.
    pub fn resumeStage(self: *Session, req: Read, site: Site, fiber: u8) !Resume {
        if (req.owner != self or req.visit != self.visit or !std.meta.eql(site, req.site) or fiber != req.fiber) return error.WrongS2StageIssuer;
        if (!self.sameRead(req)) return .superseded;
        if (req.module != null) try self.checkProgramScope(self.program_vm orelse return error.WrongS2ProgramVisit);
        if (self.pending.?.returned == .none) return .waiting;
        self.banks[req.bank] = .{ .observed = req.address, .content = .{ .read = req, .returned = self.pending.?.returned } };
        self.complete = true;
        self.pending = null;
        return .published;
    }
    pub fn beginTransfer(self: *Session, site: Site, fiber: u8) !Ticket {
        if (self.retained_final != null) return error.AwaitingS2OuterField;
        const result = try (try self.action(site, fiber)).source(site.origin);
        if (result != .transfer or result.transfer.target != .stage_bank) return error.WrongS2StageSite;
        if (self.pending) |pending| if (pending.read.fiber == fiber) return error.AwaitingS2StageIssuer;
        if (self.transfer) |v| {
            if (v.ticket.owner == self and std.meta.eql(v.ticket.site, site) and v.ticket.fiber == fiber) return v.ticket;
            return error.ConcurrentS2StageTransfer;
        }
        const ticket = Ticket{ .owner = self, .visit = self.visit, .issue = try self.next(), .site = site, .fiber = fiber, .bank = result.transfer.target.stage_bank };
        self.transfer = .{ .ticket = ticket };
        return ticket;
    }
    fn check(self: *Session, t: Ticket) !*Transfer {
        const v = if (self.transfer) |*x| x else return error.StaleS2StageTransfer;
        if (t.owner != self or t.visit != self.visit or !std.meta.eql(t, v.ticket)) return error.StaleS2StageTransfer;
        return v;
    }
    /// A20 state 1's global +0B poll, NOT a disk completion for this bank
    /// and NOT permission to run the native outer field/transition callback.
    pub fn observeReady(self: *Session, t: Ticket) !bool {
        const v = try self.check(t);
        if (v.phase != .waiting) return error.S2StagePhaseOrder;
        if (self.complete != true) return false;
        v.phase = .prephase;
        return true;
    }
    fn resident(self: *const Session, bank: u1) !Published {
        const b = self.banks[bank];
        const v = b.content orelse return error.UnboundS2StageResidency;
        if (v.read.owner != self or v.read.visit != self.visit or v.read.bank != bank or
            b.observed == null or !std.meta.eql(b.observed.?, v.read.address) or v.read.target == null) return error.UnboundS2StageResidency;
        return v;
    }
    fn checkProgramScope(self: *const Session, vm: *const event_vm.State) !void {
        if (self.program_vm != vm or self.visit != vm.room_visit) return error.WrongS2ProgramVisit;
        const room = vm.current_room orelse return error.WrongS2ProgramVisit;
        if (room.region != self.origin.region or room.area != self.origin.area or room.scene_index != self.logical or
            !std.mem.eql(u8, room.room_id, self.room_id) or vm.packet.findRoom(self.room_id) != room) return error.WrongS2ProgramVisit;
        const registry = if (vm.packet.program_calls) |*r| r else return error.UnboundS2ProgramRegistry;
        if (self.modules != registry) return error.WrongS2ProgramVisit;
    }
    /// A46 waits for the global +0B, then selects the live physical bank.
    /// The current request comes from the same real VM/visit, not from a
    /// caller-supplied site pointer or earlier match in the source graph.
    fn selectedProgram(self: *const Session, vm: *const event_vm.State) !ProgramObservation {
        try self.checkProgramScope(vm);
        const call = vm.pendingProgram() orelse return error.MissingS2PendingProgram;
        const registry = self.modules orelse return error.UnboundS2ProgramRegistry;
        if (!std.mem.eql(u8, call.room_id, self.room_id) or registry.at(self.room_id, call.event, call.pc) != call)
            return error.WrongS2ProgramSite;
        if (self.complete != true or self.pending != null) return error.AwaitingS2ProgramStage;
        const bank = try call.bank();
        const slot = self.banks[bank];
        const v = slot.content orelse return error.UnboundS2ProgramResidency;
        if (v.read.owner != self or v.read.visit != self.visit or v.read.bank != bank or
            v.read.target != null or v.read.address.region != 13 or slot.observed == null or
            !std.meta.eql(slot.observed.?, v.read.address)) return error.UnboundS2ProgramResidency;
        const module = v.read.module orelse return error.UnboundS2ProgramResidency;
        if (registry.resource(v.read.address.area) != module) return error.UnboundS2ProgramResidency;
        const source = module.family orelse return error.UnboundS2ProgramFamily;
        const base: u32 = if (bank == 0) 0x8010dc50 else 0x8015dc50;
        if (source.bank != bank or source.constructor % 4 != 0 or source.update % 4 != 0 or
            source.constructor >= module.size or source.update >= module.size or
            module.first_word < base or module.first_word - base != source.constructor) return error.UnboundS2ProgramFamily;
        return .{ .publication = v, .call = call, .resource = module, .source = source };
    }
    /// A normal transported setup cannot mint an original-image certificate.
    pub fn programForCall(self: *const Session, vm: *const event_vm.State) !ProgramObservation {
        const observed = try self.selectedProgram(vm);
        if (observed.publication.returned != .original) return error.UnboundS2ProgramResidency;
        return observed;
    }
    pub fn normalizedForCall(self: *const Session, vm: *const event_vm.State, pack: *const Package) !NormalizedProgram {
        const observed = try self.selectedProgram(vm);
        if (pack.events != vm.packet or pack.graph != self.packet) return error.WrongS2ProgramPackage;
        if (observed.publication.returned != .normalized) return error.UnboundS2NormalizedProgram;
        const image = observed.publication.returned.normalized;
        if (!std.meta.eql(image, try pack.volume.read(observed.resource))) return error.ChangedS2ProgramResidency;
        return .{ .call = observed.call, .resource = observed.resource, .image = image, .publication = observed.publication };
    }
    /// Re-sample through the same live owner. A copied session, CD issue,
    /// external overwrite, or later publication must not inherit an old root.
    pub fn validateProgram(self: *const Session, observed: ProgramObservation) !void {
        const live = try self.programForCall(self.program_vm orelse return error.WrongS2ProgramVisit);
        if (live.call != observed.call or !std.meta.eql(live.publication, observed.publication) or live.resource != observed.resource or
            !std.meta.eql(live.source, observed.source)) return error.ChangedS2ProgramResidency;
    }
    /// A20 state 2. Only modes 2/3 read bank descriptor policy at this
    /// point. The audio/fade work itself belongs to its external owner.
    pub fn observeComparison(self: *Session, t: Ticket) !void {
        const v = try self.check(t);
        if (v.phase != .prephase) return error.S2StagePhaseOrder;
        const code = (try (try self.action(t.site, t.fiber)).source(t.site.origin)).transfer;
        if (code.reset == .group_change) {
            const selected = try self.resident(t.bank);
            if (self.packet.find(self.origin).?.native_default == null or selected.read.target.?.native_default == null) return error.UnboundS2StageDescriptor;
            v.compared = selected;
        }
        v.phase = .final_sample;
    }
    /// A20 state 3's independent live-bank sample. A changed mode-2/3
    /// comparison cannot be spliced with a later winner; the supported
    /// observation refuses it. For modes 0/1/9 that made no earlier bank
    /// comparison, use the actual published winner, never a lexical hint.
    pub fn observeFinal(self: *Session, t: Ticket) !Observation {
        const v = try self.check(t);
        if (v.phase != .final_sample) return error.S2StagePhaseOrder;
        const published = try self.resident(t.bank);
        if (v.compared) |earlier| if (!std.meta.eql(earlier, published)) return error.ChangedS2StageResidency;
        const code = (try (try self.action(t.site, t.fiber)).source(t.site.origin)).transfer;
        const binding = graph.resolve(self.packet, self.geometry.rooms, published.read.address, code.arrival);
        if (binding.state != .mapped_event) return error.UnboundS2StageDestination;
        const clear = switch (code.reset) {
            .clear => true,
            .keep => false,
            .group_change => blk: {
                const now = self.packet.find(self.origin).?.native_default orelse return error.UnboundS2StageDescriptor;
                const dest = published.read.target.?.native_default orelse return error.UnboundS2StageDescriptor;
                break :blk now.group == 0xff or now.group != dest.group;
            },
        };
        self.transfer = null;
        const out = Observation{ .ticket = t, .publication = published, .binding = binding, .clears_temp20 = clear };
        self.retained_final = out;
        return out;
    }
    /// Outer phase 26 consumes the physical buffer later. This check can
    /// reject a stale final observation; it is never a scene-load/fade ack.
    pub fn validateResidency(self: *const Session, o: Observation) !void {
        const saved = self.retained_final orelse return error.StaleS2StageTransfer;
        if (o.ticket.owner != self or o.ticket.visit != self.visit or !std.meta.eql(saved.ticket, o.ticket) or !std.meta.eql(saved.publication, o.publication) or
            !saved.binding.same(o.binding) or saved.clears_temp20 != o.clears_temp20) return error.StaleS2StageTransfer;
        if (!std.meta.eql(try self.resident(o.ticket.bank), o.publication)) return error.ChangedS2StageResidency;
    }
};
