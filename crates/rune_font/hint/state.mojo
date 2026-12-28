# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType graphics state, retained `prep` state, and the bytecode VM buffers.

Deviations:
- `Vm<'a>` borrows its buffers in Rust; here `Vm` owns them (`List`s and `Zone`s are moved in and
  read back out by the caller). `DefTable::Ref/Mut` becomes `fdefs_mut` / `idefs_mut` flags.
- `Vec`-backed value stack is a fixed-length `List[Int32]` (length = `max_stack`), `sp` counts.
- Rust closures `unary`/`binary` are not ported; callers pop and push explicitly.
- `F26Dot6` is a raw `Int32`. `ZoneId`, `CoordAxis`, `ProgramKind`, `HintMode` are Int codes.
- Coordinates are `List[Int16]` (raw 2.14).
- Stack and call-stack overflow/underflow raise `HintError` as in Rust.
"""
from rune_font.hint.error import *
from rune_font.hint.math import *
from rune_font.hint.zone import *
from rune_font.hint.mode import *

comptime MAX_CALL_DEPTH = 64
comptime MAX_INSTRUCTIONS = 1000000


@fieldwise_init
struct CallFrame(Copyable, ImplicitlyCopyable):
    var caller: Int
    var return_pc: Int
    var count: UInt32
    var def_: FuncDef


def call_frame_default() -> CallFrame:
    return CallFrame(PROG_FONT, 0, 0, func_def_empty())


@fieldwise_init
struct RetainedState(Copyable, ImplicitlyCopyable):
    """Subset of the graphics state configured by `prep` and kept across glyphs."""
    var auto_flip: Bool
    var control_value_cutin: Int32
    var delta_base: UInt16
    var delta_shift: UInt16
    var instruct_control: UInt8
    var min_distance: Int32
    var scan_control: Bool
    var scan_type: Int32
    var single_width_cutin: Int32
    var single_width: Int32
    var mode: Int
    var scale: Int32
    var ppem: Int32
    var is_rotated: Bool
    var is_stretched: Bool


def retained_default() -> RetainedState:
    return RetainedState(
        True, 68, 9, 3, 0, 64, False, 0, 0, 0, HM_VERTICAL, 0, 0, False, False
    )


def retained_new(mode: Int, scale: Int32, ppem: Int32) -> RetainedState:
    var r = retained_default()
    r.mode = mode
    r.scale = scale
    r.ppem = ppem
    return r^


@fieldwise_init
struct GraphicsState(Copyable, ImplicitlyCopyable):
    var retained: RetainedState
    var proj_vector: PointI32
    var proj_axis: Int
    var dual_proj_vector: PointI32
    var dual_proj_axis: Int
    var freedom_vector: PointI32
    var freedom_axis: Int
    var fdotp: Int32
    var round_state: RoundState
    var rp0: Int
    var rp1: Int
    var rp2: Int
    var loop_counter: UInt32
    var zp0: Int
    var zp1: Int
    var zp2: Int
    var is_composite: Bool
    var backward_compatibility: Bool
    var pedantic: Bool
    var did_iup_x: Bool
    var did_iup_y: Bool


def graphics_default() -> GraphicsState:
    return GraphicsState(
        retained_default(),
        PointI32(ONE_14, 0),
        AXIS_X,
        PointI32(ONE_14, 0),
        AXIS_X,
        PointI32(ONE_14, 0),
        AXIS_X,
        ONE_14,
        RoundState.default_state(),
        0,
        0,
        0,
        1,
        ZONE_GLYPH,
        ZONE_GLYPH,
        ZONE_GLYPH,
        False,
        True,
        True,
        False,
        False,
    )


def _axis_of(v: PointI32) -> Int:
    if v.x == ONE_14:
        return AXIS_X
    if v.y == ONE_14:
        return AXIS_Y
    return AXIS_BOTH


def _wabs(x: Int32) -> Int32:
    if x >= 0:
        return x
    return wneg(x)


def graphics_reset(mut g: GraphicsState):
    """`GraphicsState::reset`: keeps `retained`, `is_composite`, `pedantic`."""
    var retained = g.retained
    var is_composite = g.is_composite
    var pedantic = g.pedantic
    g = graphics_default()
    g.retained = retained
    g.is_composite = is_composite
    g.pedantic = pedantic
    graphics_update_projection_state(g)


def graphics_reset_retained(mut g: GraphicsState):
    """`GraphicsState::reset_retained`: keeps mode, scale, ppem, rotation and stretch flags."""
    var r = g.retained
    var n = retained_default()
    n.mode = r.mode
    n.scale = r.scale
    n.ppem = r.ppem
    n.is_rotated = r.is_rotated
    n.is_stretched = r.is_stretched
    g.retained = n


def graphics_unscaled_to_pixels(g: GraphicsState) -> Int32:
    if g.is_composite:
        return 1 << 16
    return g.retained.scale


def graphics_update_projection_state(mut g: GraphicsState):
    """Recomputes `fdotp`, axis tags, and the small-`fdotp` clamp after projection changes."""
    var pv = g.proj_vector
    var dv = g.dual_proj_vector
    var fv = g.freedom_vector
    if fv.x == ONE_14:
        g.fdotp = pv.x
    elif fv.y == ONE_14:
        g.fdotp = pv.y
    else:
        g.fdotp = wrap32((Int64(pv.x) * Int64(fv.x) + Int64(pv.y) * Int64(fv.y)) >> 14)
    g.proj_axis = _axis_of(pv)
    g.dual_proj_axis = _axis_of(dv)
    if g.fdotp == ONE_14:
        g.freedom_axis = _axis_of(fv)
    else:
        g.freedom_axis = AXIS_BOTH
    if _wabs(g.fdotp) < 0x400:
        g.fdotp = ONE_14


def graphics_project(g: GraphicsState, v1: Point26, v2: Point26) -> Int32:
    """Projects `v1 - v2` onto the current projection vector (26.6 result)."""
    if g.proj_axis == AXIS_X:
        return wsub(v1.x, v2.x)
    if g.proj_axis == AXIS_Y:
        return wsub(v1.y, v2.y)
    return dot14(wsub(v1.x, v2.x), wsub(v1.y, v2.y), g.proj_vector.x, g.proj_vector.y)


def graphics_dual_project(g: GraphicsState, v1: Point26, v2: Point26) -> Int32:
    if g.dual_proj_axis == AXIS_X:
        return wsub(v1.x, v2.x)
    if g.dual_proj_axis == AXIS_Y:
        return wsub(v1.y, v2.y)
    return dot14(wsub(v1.x, v2.x), wsub(v1.y, v2.y), g.dual_proj_vector.x, g.dual_proj_vector.y)


def graphics_dual_project_unscaled(g: GraphicsState, v1: PointI32, v2: PointI32) -> Int32:
    if g.dual_proj_axis == AXIS_X:
        return wsub(v1.x, v2.x)
    if g.dual_proj_axis == AXIS_Y:
        return wsub(v1.y, v2.y)
    return dot14(wsub(v1.x, v2.x), wsub(v1.y, v2.y), g.dual_proj_vector.x, g.dual_proj_vector.y)


def compute_loop_limit(cvt_len: Int, point_count: Int) -> Int:
    """FreeType-compatible loop and backward-jump budget for one program invocation."""
    if point_count > 0:
        var a = point_count * 10
        if a < 50:
            a = 50
        var b = cvt_len // 10
        if b < 50:
            b = 50
        return a + b
    return 300 + cvt_len * 22


struct Vm(Copyable):
    """TrueType bytecode VM. Owns its buffers; the caller moves them out after `run`."""
    var graphics: GraphicsState
    var stack: List[Int32]
    var sp: Int
    var cvt: List[Int32]
    var storage: List[Int32]
    var twilight: Zone
    var glyph: Zone
    var fdefs: List[FuncDef]
    var idefs: List[FuncDef]
    var fdefs_mut: Bool
    var idefs_mut: Bool
    var coords: List[Int16]
    var axis_count: UInt16
    var programs: List[List[UInt8]]
    var max_instructions: Int
    var executed: Int
    var backward_jumps: Int
    var loop_calls: Int
    var loop_limit: Int
    var call_stack: List[CallFrame]
    var call_depth: Int
    var initial_program: Int
    var current_program: Int
    var pc: Int

    def __init__(
        out self,
        retained: RetainedState,
        var stack: List[Int32],
        var cvt: List[Int32],
        var storage: List[Int32],
        var twilight: Zone,
        var glyph: Zone,
        var fdefs: List[FuncDef],
        var idefs: List[FuncDef],
        fdefs_mut: Bool,
        idefs_mut: Bool,
        var coords: List[Int16],
        axis_count: UInt16,
    ):
        var loop_limit = compute_loop_limit(len(cvt), len(glyph.cur))
        var g = graphics_default()
        g.retained = retained
        g.pedantic = True
        self.graphics = g^
        self.stack = stack^
        self.sp = 0
        self.cvt = cvt^
        self.storage = storage^
        self.twilight = twilight^
        self.glyph = glyph^
        self.fdefs = fdefs^
        self.idefs = idefs^
        self.fdefs_mut = fdefs_mut
        self.idefs_mut = idefs_mut
        self.coords = coords^
        self.axis_count = axis_count
        self.programs = List[List[UInt8]]()
        self.programs.append(List[UInt8]())
        self.programs.append(List[UInt8]())
        self.programs.append(List[UInt8]())
        self.max_instructions = MAX_INSTRUCTIONS
        self.executed = 0
        self.backward_jumps = 0
        self.loop_calls = 0
        self.loop_limit = loop_limit
        self.call_stack = List[CallFrame](length=MAX_CALL_DEPTH, fill=call_frame_default())
        self.call_depth = 0
        self.initial_program = PROG_GLYPH
        self.current_program = PROG_GLYPH
        self.pc = 0

    def zone_len(self, id: Int) -> Int:
        if id == ZONE_TWILIGHT:
            return len(self.twilight.cur)
        return len(self.glyph.cur)

    def in_bounds(self, id: Int, index: Int) -> Bool:
        return index >= 0 and index < self.zone_len(id)

    def push(mut self, value: Int32) raises HintError:
        if self.sp >= len(self.stack):
            raise HintError(HE_STACK_OVERFLOW, 0)
        self.stack[self.sp] = value
        self.sp += 1

    def pop(mut self) raises HintError -> Int32:
        if self.sp > 0:
            self.sp -= 1
            return self.stack[self.sp]
        if self.graphics.pedantic:
            raise HintError(HE_STACK_UNDERFLOW, 0)
        return 0

    def zone_point(self, id: Int, index: Int) raises HintError -> Point26:
        """`Vm::zone(id).point(index)`."""
        if id == ZONE_TWILIGHT:
            return self.twilight.point(index)
        return self.glyph.point(index)

    def zone_original(self, id: Int, index: Int) raises HintError -> Point26:
        if id == ZONE_TWILIGHT:
            return self.twilight.original(index)
        return self.glyph.original(index)

    def zone_unscaled(self, id: Int, index: Int) -> PointI32:
        if id == ZONE_TWILIGHT:
            return self.twilight.unscaled_point(index)
        return self.glyph.unscaled_point(index)

    def zone_contour(self, id: Int, index: Int) raises HintError -> UInt16:
        if id == ZONE_TWILIGHT:
            return self.twilight.contour(index)
        return self.glyph.contour(index)

    def zone_contours(self, id: Int) -> List[UInt16]:
        """Copy of the contour end indices of zone `id` (read-only use)."""
        if id == ZONE_TWILIGHT:
            return self.twilight.contours.copy()
        return self.glyph.contours.copy()

    def zone_set_point(mut self, id: Int, index: Int, p: Point26) raises HintError:
        """`*zone.point_mut(index) = p`."""
        if id == ZONE_TWILIGHT:
            self.twilight.check_point(index)
            self.twilight.cur[index] = p
        else:
            self.glyph.check_point(index)
            self.glyph.cur[index] = p

    def zone_set_original(mut self, id: Int, index: Int, p: Point26) raises HintError:
        """`*zone.original_mut(index) = p`."""
        if id == ZONE_TWILIGHT:
            if index < 0 or index >= len(self.twilight.orig):
                raise HintError(HE_INVALID_POINT_INDEX, index)
            self.twilight.orig[index] = p
        else:
            if index < 0 or index >= len(self.glyph.orig):
                raise HintError(HE_INVALID_POINT_INDEX, index)
            self.glyph.orig[index] = p

    def zone_touch(mut self, id: Int, index: Int, axis: Int) raises HintError:
        if id == ZONE_TWILIGHT:
            self.twilight.touch(index, axis)
        else:
            self.glyph.touch(index, axis)

    def zone_untouch(mut self, id: Int, index: Int, axis: Int) raises HintError:
        if id == ZONE_TWILIGHT:
            self.twilight.untouch(index, axis)
        else:
            self.glyph.untouch(index, axis)

    def zone_is_touched(self, id: Int, index: Int, axis: Int) raises HintError -> Bool:
        if id == ZONE_TWILIGHT:
            return self.twilight.is_touched(index, axis)
        return self.glyph.is_touched(index, axis)

    def charge_instruction(mut self) raises HintError:
        self.executed += 1
        if self.executed > self.max_instructions:
            raise HintError(HE_INSTRUCTION_BUDGET, 0)

    def charge_items(mut self, items: Int) raises HintError:
        if items > 1:
            self.executed += items - 1
        if self.executed > self.max_instructions:
            raise HintError(HE_INSTRUCTION_BUDGET, 0)

    def reset_program(mut self, kind: Int, is_composite: Bool):
        """`Vm::reset_program`: prepares a program run (font, prep, or glyph)."""
        self.initial_program = kind
        self.current_program = kind
        self.sp = 0
        self.pc = 0
        self.call_depth = 0
        self.executed = 0
        self.backward_jumps = 0
        self.loop_calls = 0
        var pt_count = 0
        if kind == PROG_GLYPH:
            pt_count = len(self.glyph.cur)
        self.loop_limit = compute_loop_limit(len(self.cvt), pt_count)
        self.graphics.is_composite = is_composite
        graphics_reset(self.graphics)
        if kind == PROG_FONT:
            if self.fdefs_mut:
                for i in range(len(self.fdefs)):
                    self.fdefs[i] = func_def_empty()
            if self.idefs_mut:
                for i in range(len(self.idefs)):
                    self.idefs[i] = func_def_empty()
        elif kind == PROG_PREP:
            self.graphics.backward_compatibility = False
        else:
            if (self.graphics.retained.instruct_control & 0x02) != 0:
                graphics_reset_retained(self.graphics)
            self.graphics.backward_compatibility = hm_backward_compatibility(
                self.graphics.retained.mode, self.graphics.retained.instruct_control
            )
