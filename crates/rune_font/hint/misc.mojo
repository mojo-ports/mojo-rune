# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/misc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Storage, CVT, `SCANCTRL`/`SCANTYPE`/`INSTCTRL`/`GETINFO` opcodes and `cvar` deltas.

Deviations:
- Rust `pop_usize` (`as usize`) keeps the signed Int32 value as `Int`; negative indices fail the
  same bounds check. Error payloads print signed values (Rust prints the wrapped usize).
- `op_getvariation` and `op_getdata` call `do_call`, so they live in `exec.mojo` (no import cycle).
- Font-layer `cvar` errors are `HintError` text values (`font_error`), not `FontError` variants.
"""
from rune_font.be import Cursor, slice_at, u16_at, round_f32_to_i32
from rune_font.gvar import read_tuple, tuple_scalar, read_packed_points, read_packed_deltas
from rune_font.outline_glyph import has_non_zero_coords
from rune_font.hint.error import *
from rune_font.hint.math import mul_16dot16
from rune_font.hint.state import Vm
from rune_font.hint.mode import *
from rune_font.hint.zone import PROG_GLYPH, PROG_PREP, PROG_FONT

comptime GETINFO_VERSION: Int32 = 40
comptime GETINFO_SEL_VERSION: Int32 = 1 << 0
comptime GETINFO_SEL_ROTATED: Int32 = 1 << 1
comptime GETINFO_RES_ROTATED: Int32 = 1 << 8
comptime GETINFO_SEL_STRETCHED: Int32 = 1 << 2
comptime GETINFO_RES_STRETCHED: Int32 = 1 << 9
comptime GETINFO_SEL_VARIATIONS: Int32 = 1 << 3
comptime GETINFO_RES_VARIATIONS: Int32 = 1 << 10
comptime GETINFO_SEL_CLEARTYPE: Int32 = 1 << 6
comptime GETINFO_RES_CLEARTYPE: Int32 = 1 << 13
comptime GETINFO_SEL_SUBPIXEL_POS: Int32 = 1 << 10
comptime GETINFO_RES_SUBPIXEL_POS: Int32 = 1 << 17
comptime GETINFO_SEL_SYMMETRIC: Int32 = 1 << 11
comptime GETINFO_RES_SYMMETRIC: Int32 = 1 << 18
comptime GETINFO_SEL_GRAYSCALE_CLEARTYPE: Int32 = 1 << 12
comptime GETINFO_RES_GRAYSCALE_CLEARTYPE: Int32 = 1 << 19

comptime CVAR_SHARED_POINT_NUMBERS: UInt16 = 0x8000
comptime CVAR_COUNT_MASK: UInt16 = 0x0FFF
comptime CVAR_EMBEDDED_PEAK_TUPLE: UInt16 = 0x8000
comptime CVAR_INTERMEDIATE_REGION: UInt16 = 0x4000
comptime CVAR_PRIVATE_POINT_NUMBERS: UInt16 = 0x2000


def _in_range(loc: Int, n: Int) -> Bool:
    return loc >= 0 and loc < n


def op_ws(mut vm: Vm) raises HintError:
    """`WS`: writes storage[loc] = value."""
    var value = vm.pop()
    var loc = Int(vm.pop())
    if _in_range(loc, len(vm.storage)):
        vm.storage[loc] = value
    elif vm.graphics.pedantic:
        raise HintError(HE_INVALID_STORAGE_INDEX, loc)


def op_rs(mut vm: Vm) raises HintError:
    """`RS`: reads storage[loc]."""
    var loc = Int(vm.pop())
    var value: Int32 = 0
    if _in_range(loc, len(vm.storage)):
        value = vm.storage[loc]
    elif vm.graphics.pedantic:
        raise HintError(HE_INVALID_STORAGE_INDEX, loc)
    vm.push(value)


def op_wcvtp(mut vm: Vm) raises HintError:
    """`WCVTP`: writes a CVT entry in 26.6 pixels."""
    var value = vm.pop()
    var loc = Int(vm.pop())
    if _in_range(loc, len(vm.cvt)):
        vm.cvt[loc] = value
    elif vm.graphics.pedantic:
        raise HintError(HE_INVALID_CVT_INDEX, loc)


def op_wcvtf(mut vm: Vm) raises HintError:
    """`WCVTF`: writes a CVT entry in font units scaled by the current scale."""
    var value = vm.pop()
    var loc = Int(vm.pop())
    var scaled = mul_16dot16(value, vm.graphics.retained.scale)
    if _in_range(loc, len(vm.cvt)):
        vm.cvt[loc] = scaled
    elif vm.graphics.pedantic:
        raise HintError(HE_INVALID_CVT_INDEX, loc)


def op_rcvt(mut vm: Vm) raises HintError:
    """`RCVT`: reads a CVT entry."""
    var loc = Int(vm.pop())
    var value: Int32 = 0
    if _in_range(loc, len(vm.cvt)):
        value = vm.cvt[loc]
    elif vm.graphics.pedantic:
        raise HintError(HE_INVALID_CVT_INDEX, loc)
    vm.push(value)


def op_scanctrl(mut vm: Vm) raises HintError:
    """`SCANCTRL`: sets the scan-conversion control flag from the threshold and flag bits."""
    var n = vm.pop()
    var threshold = n & 0xFF
    if threshold == 0xFF:
        vm.graphics.retained.scan_control = True
    elif threshold == 0:
        vm.graphics.retained.scan_control = False
    else:
        if (n & 0x0100) != 0 and vm.graphics.retained.ppem <= threshold:
            vm.graphics.retained.scan_control = True
        if (n & 0x0200) != 0 and vm.graphics.retained.is_rotated:
            vm.graphics.retained.scan_control = True
        if (n & 0x0400) != 0 and vm.graphics.retained.is_stretched:
            vm.graphics.retained.scan_control = True
        if (n & 0x0800) != 0 and vm.graphics.retained.ppem > threshold:
            vm.graphics.retained.scan_control = False
        if (n & 0x1000) != 0 and vm.graphics.retained.is_rotated:
            vm.graphics.retained.scan_control = False
        if (n & 0x2000) != 0 and vm.graphics.retained.is_stretched:
            vm.graphics.retained.scan_control = False


def op_scantype(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.graphics.retained.scan_type = n & 0xFFFF


def op_instctrl(mut vm: Vm) raises HintError:
    """`INSTCTRL`: sets instruction-control flags (prep) or the glyph backward-compat flag."""
    var selector = vm.pop()
    var value = vm.pop()
    if selector < 1 or selector > 3:
        return
    var flag = Int32(1) << (selector - 1)
    if value != 0 and value != flag:
        return
    if selector == 3 and hm_preserves_linear_metrics(vm.graphics.retained.mode):
        return
    if vm.initial_program == PROG_PREP:
        vm.graphics.retained.instruct_control = UInt8(
            Int(vm.graphics.retained.instruct_control) & Int(~flag & 0xFF)
        )
        vm.graphics.retained.instruct_control = UInt8(
            Int(vm.graphics.retained.instruct_control) | Int(value & 0xFF)
        )
    elif vm.initial_program == PROG_GLYPH and selector == 3:
        vm.graphics.backward_compatibility = value != 4


def op_getinfo(mut vm: Vm) raises HintError:
    """`GETINFO`: reports interpreter version and feature bits (FreeType v40 layout)."""
    var selector = vm.pop()
    var r = vm.graphics.retained
    var result: Int32 = 0
    if (selector & GETINFO_SEL_VERSION) != 0:
        result = GETINFO_VERSION
    if (selector & GETINFO_SEL_ROTATED) != 0 and r.is_rotated:
        result = result | GETINFO_RES_ROTATED
    if (selector & GETINFO_SEL_STRETCHED) != 0 and r.is_stretched:
        result = result | GETINFO_RES_STRETCHED
    if (selector & GETINFO_SEL_VARIATIONS) != 0 and vm.axis_count != 0:
        result = result | GETINFO_RES_VARIATIONS
    if hm_is_smooth(r.mode):
        if (selector & GETINFO_SEL_CLEARTYPE) != 0:
            result = result | GETINFO_RES_CLEARTYPE
        if (selector & GETINFO_SEL_SUBPIXEL_POS) != 0:
            result = result | GETINFO_RES_SUBPIXEL_POS
        if (selector & GETINFO_SEL_SYMMETRIC) != 0:
            result = result | GETINFO_RES_SYMMETRIC
        if (selector & GETINFO_SEL_GRAYSCALE_CLEARTYPE) != 0 and r.mode == HM_VERTICAL:
            result = result | GETINFO_RES_GRAYSCALE_CLEARTYPE
    vm.push(result)


def apply_cvar_deltas(
    data: List[UInt8], axis_count: UInt16, coords: List[Int16], mut cvt_26: List[Int32]
) raises:
    """Applies OpenType `cvar` tuple-variation deltas to `cvt_26` (26.6 unscaled font units)."""
    if len(data) == 0 or len(cvt_26) == 0 or axis_count == 0 or not has_non_zero_coords(coords):
        return
    if len(data) < 8:
        raise font_error("invalid table cvar")
    if u16_at(data, 0).value() != 1 or u16_at(data, 2).value() != 0:
        raise font_error("unsupported font table format")
    var tv_count = u16_at(data, 4)
    var data_offset_opt = u16_at(data, 6)
    if not tv_count or not data_offset_opt:
        raise font_error("invalid table cvar")
    var data_offset = Int(data_offset_opt.value())
    if data_offset < 8 or data_offset > len(data):
        raise font_error("invalid table cvar")
    var tvc = tv_count.value()
    var has_shared = (tvc & CVAR_SHARED_POINT_NUMBERS) != 0
    var count = Int(tvc & CVAR_COUNT_MASK)
    if count == 0:
        return
    var header = Cursor(8)
    var serial = Cursor(data_offset)
    var shared_pts = List[UInt16]()
    var priv_pts = List[UInt16]()
    var raw_deltas = List[Int32]()
    var accum = List[Float32](length=len(cvt_26), fill=Float32(0.0))
    var shared_all = True
    if has_shared:
        shared_all = read_packed_points(data, serial, len(cvt_26), shared_pts)
    var ax = Int(axis_count)
    for _ in range(count):
        var var_size = Int(header.u16(data))
        var tv_index = header.u16(data)
        if header.fail:
            raise font_error("invalid table cvar")
        var has_peak = (tv_index & CVAR_EMBEDDED_PEAK_TUPLE) != 0
        var peak = List[Int16]()
        if has_peak:
            peak = read_tuple(data, header, ax)
        var has_inter = (tv_index & CVAR_INTERMEDIATE_REGION) != 0
        var start_t = List[Int16]()
        var end_t = List[Int16]()
        if has_inter:
            start_t = read_tuple(data, header, ax)
            end_t = read_tuple(data, header, ax)
        if header.fail:
            raise font_error("invalid table cvar")
        if header.offset > data_offset:
            raise font_error("invalid table cvar")
        var slice_opt = slice_at(data, serial.offset, var_size)
        if not slice_opt:
            raise font_error("invalid table cvar")
        serial.offset += var_size
        if not has_peak:
            continue
        var scalar = tuple_scalar(ax, peak, has_inter, start_t, end_t, coords)
        if scalar == 0.0:
            continue
        var tdata = slice_opt.value().copy()
        var tcur = Cursor(0)
        var use_priv = (tv_index & CVAR_PRIVATE_POINT_NUMBERS) != 0
        var is_all = True
        if use_priv:
            is_all = read_packed_points(tdata, tcur, len(cvt_26), priv_pts)
        elif has_shared:
            is_all = shared_all
        var n = len(cvt_26)
        if not is_all:
            n = len(priv_pts) if use_priv else len(shared_pts)
        read_packed_deltas(tdata, tcur, n, raw_deltas)
        if is_all:
            for i in range(len(cvt_26)):
                accum[i] += Float32(raw_deltas[i]) * scalar
        else:
            var pts = priv_pts.copy() if use_priv else shared_pts.copy()
            for k in range(len(pts)):
                var pt = Int(pts[k])
                if pt < 0 or pt >= len(cvt_26):
                    raise font_error("cvar point index out of range")
                accum[pt] += Float32(raw_deltas[k]) * scalar
    for i in range(len(cvt_26)):
        cvt_26[i] = cvt_26[i] + round_f32_to_i32(accum[i] * 64.0)
