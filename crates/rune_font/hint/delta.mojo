# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/delta.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Interpolation (`IUP`), delta moves (`DELTAP`/`DELTAC`), intersections (`ISECT`), `ALIGNPTS`,
`IP`, `UTP`.

Deviations:
- Rust `impl Zone { fn iup }` becomes `zone_iup(mut z: Zone, axis)` (no methods outside the struct).
- Rust `u32` delta arithmetic is done in Int64 and masked to 32 bits (`u32w`).
- `i64` products in `ISECT` use Int64 directly; `unsigned_abs` becomes `abs` on Int64.
"""
from rune_font.hint.error import *
from rune_font.hint.math import *
from rune_font.hint.state import *
from rune_font.hint.zone import *
from rune_font.hint.ops_point import move_point


def u32w(v: Int64) -> Int64:
    """Keeps the low 32 bits (value of a Rust `u32` wrapping computation)."""
    return v & 0xFFFFFFFF


def _iup_shift(mut z: Zone, axis: Int, p1: Int, p2: Int, p: Int) raises HintError:
    if p1 > p2 or p < p1 or p > p2:
        return
    if axis == AXIS_X:
        var delta = wsub(z.point(p).x, z.original(p).x)
        if delta != 0:
            for i in range(p1, p2 + 1):
                if i != p:
                    z.cur[i].x = wadd(z.cur[i].x, delta)
    else:
        var delta = wsub(z.point(p).y, z.original(p).y)
        if delta != 0:
            for i in range(p1, p2 + 1):
                if i != p:
                    z.cur[i].y = wadd(z.cur[i].y, delta)


def _iup_interpolate(
    mut z: Zone, axis: Int, p1: Int, p2: Int, ref1_in: Int, ref2_in: Int
) raises HintError:
    if p1 > p2:
        return
    var ref1 = ref1_in
    var ref2 = ref2_in
    var max_pts = len(z.cur)
    if len(z.orig) < max_pts:
        max_pts = len(z.orig)
    if len(z.unscaled) < max_pts:
        max_pts = len(z.unscaled)
    if ref1 >= max_pts or ref2 >= max_pts or p2 >= max_pts:
        return
    var is_x = axis == AXIS_X
    var orus1: Int32
    var orus2: Int32
    if is_x:
        orus1 = z.unscaled[ref1].x
        orus2 = z.unscaled[ref2].x
    else:
        orus1 = z.unscaled[ref1].y
        orus2 = z.unscaled[ref2].y
    if orus1 > orus2:
        var t = orus1
        orus1 = orus2
        orus2 = t
        var tr = ref1
        ref1 = ref2
        ref2 = tr
    var org1: Int32
    var org2: Int32
    var cur1: Int32
    var cur2: Int32
    if is_x:
        org1 = z.orig[ref1].x
        org2 = z.orig[ref2].x
        cur1 = z.cur[ref1].x
        cur2 = z.cur[ref2].x
    else:
        org1 = z.orig[ref1].y
        org2 = z.orig[ref2].y
        cur1 = z.cur[ref1].y
        cur2 = z.cur[ref2].y
    var delta1 = wsub(cur1, org1)
    var delta2 = wsub(cur2, org2)
    if cur1 == cur2 or orus1 == orus2:
        for i in range(p1, p2 + 1):
            var a = z.orig[i].x if is_x else z.orig[i].y
            var out: Int32
            if a <= org1:
                out = wadd(a, delta1)
            elif a >= org2:
                out = wadd(a, delta2)
            else:
                out = cur1
            if is_x:
                z.cur[i].x = out
            else:
                z.cur[i].y = out
    else:
        var scale = div_16dot16(wsub(cur2, cur1), wsub(orus2, orus1))
        for i in range(p1, p2 + 1):
            var a: Int32
            var u: Int32
            if is_x:
                a = z.orig[i].x
                u = z.unscaled[i].x
            else:
                a = z.orig[i].y
                u = z.unscaled[i].y
            var out: Int32
            if a <= org1:
                out = wadd(a, delta1)
            elif a >= org2:
                out = wadd(a, delta2)
            else:
                out = wadd(cur1, mul_16dot16(wsub(u, orus1), scale))
            if is_x:
                z.cur[i].x = out
            else:
                z.cur[i].y = out


def zone_iup(mut z: Zone, axis: Int) raises HintError:
    """`Zone::iup`: interpolates untouched points along `axis` between touched neighbours."""
    var total = len(z.cur)
    if total == 0:
        return
    var point = 0
    for ci in range(len(z.contours)):
        var end_point = Int(z.contour(ci))
        if end_point >= total:
            end_point = total - 1
        var first_point = point
        if first_point > end_point:
            continue
        while point <= end_point and not z.is_touched(point, axis):
            point += 1
        if point <= end_point:
            var first_touched = point
            var cur_touched = point
            point += 1
            while point <= end_point:
                if z.is_touched(point, axis):
                    _iup_interpolate(z, axis, cur_touched + 1, point - 1, cur_touched, point)
                    cur_touched = point
                point += 1
            if cur_touched == first_touched:
                _iup_shift(z, axis, first_point, end_point, cur_touched)
            else:
                _iup_interpolate(z, axis, cur_touched + 1, end_point, cur_touched, first_touched)
                if first_touched > first_point:
                    _iup_interpolate(
                        z, axis, first_point, first_touched - 1, cur_touched, first_touched
                    )


def op_iup(mut vm: Vm, op: UInt8) raises HintError:
    """`IUP[X]` / `IUP[Y]`, with v40 once-per-axis gating in backward-compatibility mode."""
    var axis = AXIS_X if (op & 1) != 0 else AXIS_Y
    if vm.graphics.backward_compatibility:
        if vm.graphics.did_iup_x and vm.graphics.did_iup_y:
            return
        if axis == AXIS_X:
            vm.graphics.did_iup_x = True
        else:
            vm.graphics.did_iup_y = True
    vm.charge_items(len(vm.glyph.cur))
    zone_iup(vm.glyph, axis)


def _delta_count(vm: Vm, raw_n: Int32) raises HintError -> Int:
    if raw_n < 0 and vm.graphics.pedantic:
        raise HintError(HE_INVALID_STACK_VALUE, Int(raw_n))
    if vm.graphics.pedantic:
        var want = Int(raw_n)
        if want * 2 > vm.sp:
            raise HintError(HE_STACK_UNDERFLOW, 0)
        return want
    var v = Int(raw_n)
    if v < 0:
        v = 0
    var half = vm.sp // 2
    return v if v < half else half


def _delta_step(b: Int32, bias: Int64, ppem: Int64, shift: Int) -> Optional[Int32]:
    """Returns the step (scaled by `shift`) when the delta's ppem matches, else None."""
    var c = u32w(Int64((b & 0xF0) >> 4) + bias)
    if ppem != c:
        return None
    var step = (b & 0x0F) - 8
    if step >= 0:
        step += 1
    return Optional[Int32](wrap32(Int64(step) << Int64(shift)))


def op_deltap(mut vm: Vm, base_offset: Int64) raises HintError:
    """`DELTAP1/2/3`: moves points by stacked (ppem, step) deltas."""
    var raw_n = vm.pop()
    var n = _delta_count(vm, raw_n)
    vm.charge_items(n)
    var ppem = u32w(Int64(vm.graphics.retained.ppem))
    var bias = u32w(base_offset + Int64(vm.graphics.retained.delta_base))
    var shift_i = 6 - Int(vm.graphics.retained.delta_shift)
    if shift_i < 0:
        shift_i = 0
    var zp0 = vm.graphics.zp0
    var back_compat = vm.graphics.backward_compatibility
    var did_iup = vm.graphics.did_iup_x and vm.graphics.did_iup_y
    var is_comp_y = vm.graphics.is_composite and vm.graphics.freedom_vector.y != 0
    var pedantic = vm.graphics.pedantic
    for _ in range(n):
        var p = Int(vm.pop())
        var b = vm.pop()
        if not vm.in_bounds(zp0, p):
            if pedantic:
                raise HintError(HE_INVALID_POINT_INDEX, p)
            continue
        var step_opt = _delta_step(b, bias, ppem, shift_i)
        if step_opt:
            var dist = step_opt.value()
            if back_compat:
                var touched_y = vm.zone_is_touched(zp0, p, AXIS_Y)
                if not did_iup and (is_comp_y or touched_y):
                    move_point_from_delta(vm, zp0, p, dist)
            else:
                move_point_from_delta(vm, zp0, p, dist)


def op_deltac(mut vm: Vm, base_offset: Int64) raises HintError:
    """`DELTAC1/2/3`: adjusts CVT entries by stacked (ppem, step) deltas."""
    var raw_n = vm.pop()
    var n = _delta_count(vm, raw_n)
    vm.charge_items(n)
    var ppem = u32w(Int64(vm.graphics.retained.ppem))
    var bias = u32w(base_offset + Int64(vm.graphics.retained.delta_base))
    var shift_i = 6 - Int(vm.graphics.retained.delta_shift)
    if shift_i < 0:
        shift_i = 0
    var pedantic = vm.graphics.pedantic
    for _ in range(n):
        var cvt_ix = Int(vm.pop())
        var b = vm.pop()
        var step_opt = _delta_step(b, bias, ppem, shift_i)
        if step_opt:
            var dist = step_opt.value()
            if cvt_ix >= 0 and cvt_ix < len(vm.cvt):
                vm.cvt[cvt_ix] = wadd(vm.cvt[cvt_ix], dist)
            elif pedantic:
                raise HintError(HE_INVALID_CVT_INDEX, cvt_ix)


def move_point_from_delta(mut vm: Vm, zone: Int, index: Int, dist: Int32) raises HintError:
    """`move_point` as called from the delta opcodes."""
    move_point(vm, zone, index, dist)


def op_isect(mut vm: Vm) raises HintError:
    """`ISECT`: places a point at the intersection of two lines."""
    var b1 = Int(vm.pop())
    var b0 = Int(vm.pop())
    var a1 = Int(vm.pop())
    var a0 = Int(vm.pop())
    var p = Int(vm.pop())
    var pa0 = vm.zone_point(vm.graphics.zp1, a0)
    var pa1 = vm.zone_point(vm.graphics.zp1, a1)
    var pb0 = vm.zone_point(vm.graphics.zp0, b0)
    var pb1 = vm.zone_point(vm.graphics.zp0, b1)
    var dbx = wsub(pb1.x, pb0.x)
    var dby = wsub(pb1.y, pb0.y)
    var dax = wsub(pa1.x, pa0.x)
    var day = wsub(pa1.y, pa0.y)
    var dx = wsub(pb0.x, pa0.x)
    var dy = wsub(pb0.y, pa0.y)
    var disc = wadd(mul_div(dax, wneg(dby), 64), mul_div(day, dbx, 64))
    var dot = wadd(mul_div(dax, dbx, 64), mul_div(day, dby, 64))
    var nx: Int32
    var ny: Int32
    var disc_abs = abs(Int64(disc))
    var dot_abs = abs(Int64(dot))
    if disc != 0 and disc_abs * 19 > dot_abs:
        var v = wadd(mul_div(dx, wneg(dby), 64), mul_div(dy, dbx, 64))
        nx = wadd(pa0.x, mul_div(v, dax, disc))
        ny = wadd(pa0.y, mul_div(v, day, disc))
    else:
        var sx = Int64(pa0.x) + Int64(pa1.x) + Int64(pb0.x) + Int64(pb1.x)
        var sy = Int64(pa0.y) + Int64(pa1.y) + Int64(pb0.y) + Int64(pb1.y)
        nx = wrap32(sx / 4)
        ny = wrap32(sy / 4)
    var zp2 = vm.graphics.zp2
    vm.zone_set_point(zp2, p, Point26(nx, ny))
    vm.zone_touch(zp2, p, AXIS_BOTH)


def op_alignpts(mut vm: Vm) raises HintError:
    """`ALIGNPTS`: moves two points to the midpoint of their projected distance."""
    var p2 = Int(vm.pop())
    var p1 = Int(vm.pop())
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var dist = graphics_project(vm.graphics, vm.zone_point(zp0, p2), vm.zone_point(zp1, p1)) / 2
    move_point_from_delta(vm, zp1, p1, dist)
    move_point_from_delta(vm, zp0, p2, wneg(dist))


def op_ip(mut vm: Vm) raises HintError:
    """`IP`: interpolates points between two reference points on the original outline."""
    var count = Int(vm.graphics.loop_counter)
    vm.graphics.loop_counter = 1
    vm.charge_items(count)
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var zp2 = vm.graphics.zp2
    var rp1 = vm.graphics.rp1
    var rp2 = vm.graphics.rp2
    if not vm.graphics.pedantic and (not vm.in_bounds(zp0, rp1) or not vm.in_bounds(zp1, rp2)):
        return
    var in_twilight = zp0 == ZONE_TWILIGHT or zp1 == ZONE_TWILIGHT or zp2 == ZONE_TWILIGHT
    var orus_base: Point26
    if in_twilight:
        orus_base = vm.zone_original(zp0, rp1)
    else:
        var u = vm.zone_unscaled(zp0, rp1)
        orus_base = Point26(u.x, u.y)
    var cur_base = vm.zone_point(zp0, rp1)
    var old_range: Int32
    if in_twilight:
        old_range = graphics_dual_project(vm.graphics, vm.zone_original(zp1, rp2), orus_base)
    else:
        var u = vm.zone_unscaled(zp1, rp2)
        old_range = graphics_dual_project(vm.graphics, Point26(u.x, u.y), orus_base)
    var cur_range = graphics_project(vm.graphics, vm.zone_point(zp1, rp2), cur_base)
    for _ in range(count):
        var p = Int(vm.pop())
        if not vm.graphics.pedantic and not vm.in_bounds(zp2, p):
            continue
        var orig_dist: Int32
        if in_twilight:
            orig_dist = graphics_dual_project(vm.graphics, vm.zone_original(zp2, p), orus_base)
        else:
            var u = vm.zone_unscaled(zp2, p)
            orig_dist = graphics_dual_project(vm.graphics, Point26(u.x, u.y), orus_base)
        var cur_dist = graphics_project(vm.graphics, vm.zone_point(zp2, p), cur_base)
        var new_dist: Int32
        if orig_dist == 0:
            new_dist = 0
        elif old_range != 0:
            new_dist = mul_div(orig_dist, cur_range, old_range)
        else:
            new_dist = orig_dist
        move_point_from_delta(vm, zp2, p, wsub(new_dist, cur_dist))


def op_utp(mut vm: Vm) raises HintError:
    """`UTP`: clears the touched flag on the freedom-vector axis of a point."""
    var p = Int(vm.pop())
    var fv = vm.graphics.freedom_vector
    var has_x = fv.x != 0
    var has_y = fv.y != 0
    var axis = -1
    if has_x and has_y:
        axis = AXIS_BOTH
    elif has_x:
        axis = AXIS_X
    elif has_y:
        axis = AXIS_Y
    if axis >= 0:
        var zp0 = vm.graphics.zp0
        vm.zone_untouch(zp0, p, axis)
