# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType v40 (ClearType / subpixel) bytecode hinting interpreter: entry points.

Holds `HintLimits`, `HintProgram`, `has_hinting`, `HintInstance` construction (`new`,
`from_program`), and the hinted outline entry point `outline_glyph_hinted`.

Deviations:
- Rust `HintMode` and `HintError` live in mode.mojo and error.mojo (moved out, see those headers).
- Rust `HintInstance` struct lives in instance.mojo; `HintScratch` in scratch.mojo.
- Rust `outline_glyph_hinted` takes `&mut GlyphScratch` plus `HintScratch` (see scratch.mojo);
  the autohint branch and the TrueType branch are chosen here, as in Rust.
- Rust `#[cfg(feature = ...)]` variants: this port is built with both `autohint` and `tt-hinting`
  on (Rust defaults). The `tt-hinting`-off and `autohint`-off variants are not ported.
- `HintInstance::new` returns an `Error` on failure (generic `raises`), see glyph.mojo.
- Rust `HintProgram<'a>` borrows table bytes; here it owns copies.
- Rust `from_program` resolves `AutoFallback*` through `has_hinting` exactly as written.
"""
from rune_font.be import *
from rune_font.metrics import Maxp
from rune_font.sfnt import FontRef
from rune_font.gvar import PHANTOM_POINTS
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink, GlyphMetrics
from rune_font.hint.math import *
from rune_font.hint.error import *
from rune_font.hint.mode import *
from rune_font.hint.zone import *
from rune_font.hint.state import *
from rune_font.hint.exec import vm_run
from rune_font.hint.misc import apply_cvar_deltas
from rune_font.hint.instance import HintInstance
from rune_font.hint.scratch import HintScratch
from rune_font.hint.glyph import outline_glyph_tt_hinted
from rune_font.hint.blues import AutoHintMetrics, autohint_metrics_from_units_per_em, autohint_metrics_from_font
from rune_font.hint.autohint import outline_glyph_autohinted, AutoHintScratch

comptime STACK_SLACK = 32
comptime MAX_PPEM: Float32 = 16777216.0
comptime TAG_MAXP = Tag(0x6D617870)
comptime TAG_FPGM = Tag(0x6670676D)
comptime TAG_PREP = Tag(0x70726570)
comptime TAG_CVT = Tag(0x63767420)
comptime TAG_CVAR = Tag(0x63766172)
comptime TAG_GLYF = Tag(0x676C7966)
comptime TAG_LOCA = Tag(0x6C6F6361)


struct HintLimits(Copyable, ImplicitlyCopyable):
    var max_zones: UInt16
    var max_twilight_points: UInt16
    var max_storage: UInt16
    var max_function_defs: UInt16
    var max_instruction_defs: UInt16
    var max_stack_elements: UInt16
    var max_size_of_instructions: UInt16

    def __init__(out self):
        self.max_zones = 0
        self.max_twilight_points = 0
        self.max_storage = 0
        self.max_function_defs = 0
        self.max_instruction_defs = 0
        self.max_stack_elements = 0
        self.max_size_of_instructions = 0


def parse_maxp(data: List[UInt8]) raises -> HintLimits:
    """`maxp` v1.0 hinting limits; zeroed for version 0.5 or a short table."""
    var err = invalid_table(TAG_MAXP)
    if len(data) < 6:
        raise err
    var version = u32_at(data, 0)
    if not version:
        raise err
    var out = HintLimits()
    if version.value() == 0x0001_0000 and len(data) >= 28:
        var a = u16_at(data, 14)
        var b = u16_at(data, 16)
        var c = u16_at(data, 18)
        var d = u16_at(data, 20)
        var e = u16_at(data, 22)
        var f = u16_at(data, 24)
        var g = u16_at(data, 26)
        if not a or not b or not c or not d or not e or not f or not g:
            raise err
        out.max_zones = a.value()
        out.max_twilight_points = b.value()
        out.max_storage = c.value()
        out.max_function_defs = d.value()
        out.max_instruction_defs = e.value()
        out.max_stack_elements = f.value()
        out.max_size_of_instructions = g.value()
    return out


struct HintProgram(Copyable):
    """Hinting tables and limits of a face (`fpgm`, `prep`, `cvt `, `cvar`, `maxp`)."""
    var fpgm: List[UInt8]
    var prep: List[UInt8]
    var cvt: List[UInt8]
    var cvar: List[UInt8]
    var limits: HintLimits
    var units_per_em: UInt16
    var head_flags: UInt16
    var axis_count: UInt16
    var has_glyf: Bool

    def __init__(out self, font: FontRef) raises:
        var head = font.head()
        self.limits = parse_maxp(font.expect_table(TAG_MAXP))
        var f = font.table_data(TAG_FPGM)
        self.fpgm = f.take() if f else List[UInt8]()
        var p = font.table_data(TAG_PREP)
        self.prep = p.take() if p else List[UInt8]()
        var c = font.table_data(TAG_CVT)
        self.cvt = c.take() if c else List[UInt8]()
        var v = font.table_data(TAG_CVAR)
        self.cvar = v.take() if v else List[UInt8]()
        var gv = font.gvar()
        if gv:
            self.axis_count = gv.value().axis_count
        else:
            var fv = font.fvar()
            self.axis_count = fv.value().axis_count if fv else 0
        self.units_per_em = head.units_per_em
        self.head_flags = head.flags
        self.has_glyf = Bool(font.table_record(TAG_GLYF)) and Bool(font.table_record(TAG_LOCA))

    def cvt_len(self) -> Int:
        return len(self.cvt) // 2

    def has_hinting(self) -> Bool:
        return self.has_glyf and not (
            self.limits.max_size_of_instructions == 0
            and len(self.fpgm) == 0
            and len(self.prep) == 0
        )


def has_hinting(font: FontRef) -> Bool:
    """`true` when the face has `glyf` outlines and any TrueType bytecode."""
    if not font.table_record(TAG_GLYF) or not font.table_record(TAG_LOCA):
        return False
    var fpgm_len = 0
    var prep_len = 0
    var fr = font.table_record(TAG_FPGM)
    if fr:
        fpgm_len = Int(fr.value().length)
    var pr = font.table_record(TAG_PREP)
    if pr:
        prep_len = Int(pr.value().length)
    var max_ins: UInt16 = 0
    var md = font.table_data(TAG_MAXP)
    if md:
        try:
            max_ins = parse_maxp(md.value()).max_size_of_instructions
        except:
            max_ins = 0
    return not (max_ins == 0 and fpgm_len == 0 and prep_len == 0)


def _empty_instance(
    program: HintProgram,
    ppem: Float32,
    coords: List[Int16],
    requested: Int,
    effective: Int,
    var autohint: Optional[AutoHintMetrics],
) -> HintInstance:
    var inst = HintInstance()
    inst.retained = retained_new(effective, 0, 0)
    inst.max_stack = 0
    inst.axis_count = program.axis_count
    inst.units_per_em = program.units_per_em
    inst.ppem = ppem
    inst.coords = coords.copy()
    inst.has_glyf = program.has_glyf
    inst.requested_mode = requested
    inst.autohint = autohint^
    return inst^


def instance_from_program(
    program: HintProgram, ppem: Float32, coords: List[Int16], mode: Int
) raises -> HintInstance:
    """`HintInstance::from_program`: runs `fpgm` and `prep` for `ppem` and `coords`."""
    if not (ppem == ppem) or ppem <= 0.0 or ppem >= MAX_PPEM:
        raise Error("invalid non-positive or non-finite hinting ppem")
    var has_hint = program.has_hinting()
    var resolved = mode
    if mode == HM_AUTO_FALLBACK and has_hint:
        resolved = HM_VERTICAL
    elif mode == HM_AUTO_FALLBACK_LCD and has_hint:
        resolved = HM_SMOOTH_LCD
    elif mode == HM_AUTO_FALLBACK or mode == HM_AUTO_FALLBACK_LCD:
        resolved = HM_AUTO_LIGHT
    if resolved == HM_AUTO_LIGHT:
        return _empty_instance(
            program,
            ppem,
            coords,
            mode,
            resolved,
            Optional[AutoHintMetrics](autohint_metrics_from_units_per_em(program.units_per_em, ppem)),
        )
    if resolved == HM_NONE or resolved == HM_AUTO_LIGHT or not program.has_glyf:
        var eff = HM_NONE if resolved == HM_AUTO_LIGHT else resolved
        return _empty_instance(program, ppem, coords, mode, eff, None)
    return _tt_instance(program, ppem, coords, mode, resolved)


def _tt_instance(
    program: HintProgram, ppem: Float32, coords: List[Int16], mode: Int, resolved: Int
) raises -> HintInstance:
    var sc = compute_hinted_scale(ppem, program.units_per_em, program.head_flags)
    if not sc:
        raise Error("invalid non-positive or non-finite hinting ppem")
    var scale = sc.value()
    var r_ppem = compute_rounded_ppem(scale, program.units_per_em)
    var cvt_len = program.cvt_len()
    var cvt = List[Int32]()
    for i in range(cvt_len):
        var rv = i16_at(program.cvt, i * 2)
        var raw: Int32 = Int32(Int(rv.value())) if rv else Int32(0)
        cvt.append(raw * 64)
    if len(program.cvar) > 0:
        apply_cvar_deltas(program.cvar, program.axis_count, coords, cvt)
    var cvt_scale = scale >> 6
    for i in range(len(cvt)):
        cvt[i] = mul_16dot16(cvt[i], cvt_scale)

    var storage = List[Int32](length=Int(program.limits.max_storage), fill=0)
    var fdefs = List[FuncDef](length=Int(program.limits.max_function_defs), fill=func_def_empty())
    var idefs = List[FuncDef](length=Int(program.limits.max_instruction_defs), fill=func_def_empty())
    var tw_u16 = UInt16(min(Int(program.limits.max_twilight_points) + PHANTOM_POINTS, 65535))
    var tw_len = Int(tw_u16)
    var twilight = Zone.new()
    twilight.resize_zero(tw_len)
    twilight.contours = List[UInt16]()
    twilight.contours.append(UInt16(min(tw_len, 65535)))
    var glyph = Zone.new()
    var max_stack = Int(program.limits.max_stack_elements) + STACK_SLACK
    var stack = List[Int32](length=max_stack, fill=0)

    var vm = Vm(
        retained_new(resolved, scale, r_ppem),
        stack^,
        cvt^,
        storage^,
        twilight^,
        glyph^,
        fdefs^,
        idefs^,
        True,
        True,
        coords.copy(),
        program.axis_count,
    )
    vm.graphics.pedantic = False
    vm_run(vm, PROG_FONT, program.fpgm.copy(), program.prep.copy(), List[UInt8](), False)
    vm_run(vm, PROG_PREP, program.fpgm.copy(), program.prep.copy(), List[UInt8](), False)

    var inst = HintInstance()
    inst.fdefs = vm.fdefs.copy()
    inst.idefs = vm.idefs.copy()
    inst.cvt = vm.cvt.copy()
    inst.storage = vm.storage.copy()
    inst.twilight_orig = vm.twilight.orig.copy()
    inst.twilight_cur = vm.twilight.cur.copy()
    inst.twilight_tags = vm.twilight.tags.copy()
    inst.retained = vm.graphics.retained
    inst.max_stack = max_stack
    inst.axis_count = program.axis_count
    inst.units_per_em = program.units_per_em
    inst.ppem = ppem
    inst.coords = coords.copy()
    inst.has_glyf = True
    inst.requested_mode = mode
    inst.autohint = None
    return inst^


def new_hint_instance(font: FontRef, ppem: Float32, coords: List[Int16], mode: Int) raises -> HintInstance:
    """`HintInstance::new`: parses the hinting tables, builds the instance, and attaches the
    autohint blue-zone metrics when light autohinting is active."""
    var program = HintProgram(font)
    var inst = instance_from_program(program, ppem, coords, mode)
    if inst.uses_autohint():
        inst.autohint = Optional[AutoHintMetrics](autohint_metrics_from_font(font, ppem, coords))
    return inst^


def outline_glyph_hinted[S: OutlineSink](
    font: FontRef,
    imm inst: HintInstance,
    gid: UInt16,
    mut glyf: GlyphScratch,
    mut hint: HintScratch,
    mut sink: S,
) raises -> GlyphMetrics:
    """Emits a glyph outline in scaled pixel coordinates (`ppem`, y-up) hinted with `inst`."""
    if inst.autohint:
        return outline_glyph_autohinted(
            font,
            inst.ppem,
            inst.units_per_em,
            inst.coords,
            inst.autohint.value(),
            gid,
            glyf,
            hint.auto,
            sink,
        )
    return outline_glyph_tt_hinted(font, inst, gid, glyf, hint, sink)
