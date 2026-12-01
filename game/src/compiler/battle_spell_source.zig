//! Static MIPS callback analyzer, scalar channel compiler, constructor loop
//! lowerer, column motion compiler, and screen-flash extractor for spells 1..33.
//!
//! Python reference oracles:
//!   kit/tools/spell_scene_source.py
//!   kit/tools/spell_scene_objects.py
//!   kit/tools/spell_scene_columns.py
//!   kit/tools/spell_scene_support.py
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const items = @import("items.zig");
const spell_bindings = @import("spell_bindings.zig");

pub const main_base: u32 = items.main_base;

const mips = @import("battle_spells/mips.zig");
const tl = @import("battle_spells/timeline.zig");
const sc = @import("battle_spells/scalars.zig");
const obj = @import("battle_spells/objects.zig");

pub const graphic_ctor: u32 = tl.graphic_ctor;
pub const column_ctor: u32 = tl.column_ctor;
pub const column_setter: u32 = tl.column_setter;
pub const flash_ctor: u32 = tl.flash_ctor;

pub const Image = mips.Image;
pub const sx16 = mips.sx16;
pub const signed32 = mips.signed32;
pub const jumpTarget = mips.jumpTarget;
pub const OpKind = mips.OpKind;
pub const OpExpr = mips.OpExpr;
pub const MemberExpr = mips.MemberExpr;
pub const ReadExpr = mips.ReadExpr;
pub const CallVal = mips.CallVal;
pub const Value = mips.Value;
pub const evalIntOp = mips.evalIntOp;
pub const operation = mips.operation;
pub const member = mips.member;
pub const field = mips.field;
pub const containsValue = mips.containsValue;
pub const containsGlobalRootRange = mips.containsGlobalRootRange;
pub const Registers = mips.Registers;
pub const Event = mips.Event;
pub const IndirectEdges = mips.IndirectEdges;
pub const NestedSpec = mips.NestedSpec;
pub const AnalysisOpts = mips.AnalysisOpts;
pub const RecordItem = mips.RecordItem;
pub const Analysis = mips.Analysis;

pub const CameraCall = tl.CameraCall;
pub const PhaseInfo = tl.PhaseInfo;
pub const CaseEntry = tl.CaseEntry;
pub const SourceFacts = tl.SourceFacts;
pub const initialValues = tl.initialValues;

pub const SpellSource = sc.SpellSource;
pub const ScalarExpr = sc.ScalarExpr;
pub const ScalarGuard = sc.ScalarGuard;
pub const ScalarAction = sc.ScalarAction;
pub const ScalarChannel = sc.ScalarChannel;
pub const ScalarPlan = sc.ScalarPlan;
pub const scalarChannels = sc.scalarChannels;
pub const sampleScalarChannels = sc.sampleScalarChannels;
pub const TintBinding = sc.TintBinding;
pub const casterTintBinding = sc.casterTintBinding;
pub const spriteScaleBinding = sc.spriteScaleBinding;
pub const dominatedConstant = sc.dominatedConstant;
pub const stackConstant = sc.stackConstant;
pub const LoopInfo = sc.LoopInfo;
pub const countedLoop = sc.countedLoop;

pub const StoreOffset = obj.StoreOffset;
pub const SetterCall = obj.SetterCall;
pub const ConstructorObject = obj.ConstructorObject;
pub const ConstructorResult = obj.ConstructorResult;
pub const ConstructorOpts = obj.ConstructorOpts;
pub const constructors = obj.constructors;
pub const ColumnSpec = obj.ColumnSpec;
pub const fieldIncrement = obj.fieldIncrement;
pub const helperSlot = obj.helperSlot;
pub const columnConstructors = obj.columnConstructors;
pub const ColumnParam = obj.ColumnParam;
pub const column_param_offsets = obj.column_param_offsets;
pub const column_param_bits = obj.column_param_bits;
pub const ColumnBinding = obj.ColumnBinding;
pub const ColumnMotion = obj.ColumnMotion;
pub const columnMotion = obj.columnMotion;
pub const sourceTints = obj.sourceTints;
pub const sourceScales = obj.sourceScales;
pub const FlashCamResolve = obj.FlashCamResolve;
pub const ScreenWashData = obj.ScreenWashData;
pub const screenFlashes = obj.screenFlashes;
pub const OrbitRandomFields = obj.OrbitRandomFields;
pub const orbitRandomParameters = obj.orbitRandomParameters;

test {
    _ = tl;
    _ = sc;
    _ = obj;
}

// =========================================================================
// Tests
// =========================================================================

test "operation and member symbolic simplification" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const a = arena_impl.allocator();

    const g = Value{ .global_addr = 0x8017A030 };
    const off4 = try operation(a, .add, g, .{ .int_lit = 4 });
    const m = try member(a, off4, 16);
    try std.testing.expect(m == .member);
    try std.testing.expectEqual(@as(i32, 20), m.member.offset);
    try std.testing.expect(Value.eql(m.member.base, g));
    try std.testing.expectEqual(@as(i32, -8), (try operation(a, .sar, .{ .int_lit = -0x8000 }, .{ .int_lit = 12 })).int_lit);
}

test "battle_spell_source matches Python oracle invariants across all 33 disc spells" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    var env = try std.testing.environ.createMap(arena);
    defer env.deinit();
    var image_file = (try disc.resolveIfPresent(.{
        .io = io,
        .allocator = arena,
        .environ = &env,
    }, null)) orelse return error.SkipZigTest;
    defer image_file.close(io);

    const entries = try catalog.readCatalog(io, arena, &image_file);
    const main = try catalog.loadMain(io, arena, &image_file, entries);
    const main_exe = main.body;
    const img = Image{ .body = main_exe };

    const bindings = try spell_bindings.compile(arena, main_exe);
    var col_spells: usize = 0;
    var total_objs: usize = 0;
    for (bindings, 1..) |sp, sid| {
        var spell = SpellSource{ .arena = arena, .image = img, .initializer = sp.initializer };
        const res = try spell.analyze();
        const tint = try casterTintBinding(arena, res.facts, res.analysis);
        const objs = try constructors(arena, img, res.facts, .{});
        const cols = try columnConstructors(arena, img, res.facts);
        try std.testing.expectEqual(@as(usize, 0), objs.blocked);
        total_objs += objs.objects.len;
        if (cols.len > 0) col_spells += 1;

        if (sid == 1) {
            try std.testing.expectEqual(@as(i32, 184), res.facts.phase_offset);
            try std.testing.expectEqual(@as(i32, 180), res.facts.clock_offset);
            try std.testing.expectEqual(@as(i32, 176), tint.?.field_offset);
            try std.testing.expectEqual(@as(usize, 17), objs.objects.len);
        } else if (sid == 32) {
            try std.testing.expectEqual(@as(usize, 6), res.facts.phases.len);
            try std.testing.expect(tint == null);
            try std.testing.expectEqual(@as(usize, 72), objs.objects.len);
        } else if (sid == 33) {
            try std.testing.expectEqual(@as(usize, 5), cols.len);
            const cm = try columnMotion(&spell);
            try std.testing.expectEqual(@as(usize, 5), cm.columns.len);
        }
    }
    try std.testing.expectEqual(@as(usize, 14), col_spells);
    try std.testing.expectEqual(@as(usize, 990), total_objs);
    var fourth = SpellSource{ .arena = arena, .image = img, .initializer = bindings[3].initializer };
    const fl4 = try screenFlashes(&fourth, null);
    try std.testing.expect(fl4.len > 0);
}
