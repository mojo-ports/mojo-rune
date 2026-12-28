# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/ops_point.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType point-movement opcodes: `MDAP`, `MIAP`, `MDRP`, `MIRP`, `SHP`, `SHC`, `SHZ`, `SHPIX`,
`MSIRP`, `ALIGNRP`, `GC`, `SCFS`, `MD`, `MPPEM`, `MPS`.

Deviations:
- The Rust `&mut Zone` helpers take the zone by `mut` argument; the caller selects
  `vm.twilight` or `vm.glyph` (`ZONE_*` codes).
- Rust `usize` indices are signed `Int` here. Where Rust relied on wrapping `usize` (negative
  values becoming huge), the code tests `< 0` explicitly so the same branch is taken.
- `F26Dot6` arithmetic uses `wadd`/`wsub`/`wneg`/`wabs` from `math.mojo`.
"""
from rune_font.hint.error import *
from rune_font.hint.math import *
from rune_font.hint.state import *
from rune_font.hint.zone import *


@fieldwise_init
struct PointDisp(Copyable, ImplicitlyCopyable):
    var zone: Int
    var point_ix: Int
    var dx: Int32
    var dy: Int32


def _mul_div_fv(distance: Int32, fv: Int32, fdotp: Int32) -> Int32:
    return mul_div(distance, fv, fdotp)


def move_original(mut vm: Vm, zone: Int, index: Int, distance: Int32) raises HintError:
    """Moves an original (unhinted) point along the freedom vector."""
    var fv = vm.graphics.freedom_vector
    var fdotp = vm.graphics.fdotp
    var axis = vm.graphics.freedom_axis
    if zone == ZONE_TWILIGHT:
        _move_original_in(vm.twilight, index, distance, fv, fdotp, axis)
    else:
        _move_original_in(vm.glyph, index, distance, fv, fdotp, axis)


def _move_original_in(
    mut z: Zone, index: Int, distance: Int32, fv: PointI32, fdotp: Int32, axis: Int
) raises HintError:
    if index < 0 or index >= len(z.orig):
        raise HintError(HE_INVALID_POINT_INDEX, index)
    if axis == AXIS_X:
        z.orig[index].x = wadd(z.orig[index].x, distance)
    elif axis == AXIS_Y:
        z.orig[index].y = wadd(z.orig[index].y, distance)
    else:
        if fv.x != 0:
            z.orig[index].x = wadd(z.orig[index].x, _mul_div_fv(distance, fv.x, fdotp))
        if fv.y != 0:
            z.orig[index].y = wadd(z.orig[index].y, _mul_div_fv(distance, fv.y, fdotp))


def move_point(mut vm: Vm, zone: Int, index: Int, distance: Int32) raises HintError:
    """Moves a current point along the freedom vector, honouring v40 backward compatibility."""
    var back_compat = vm.graphics.backward_compatibility
    var post_iup = back_compat and vm.graphics.did_iup_x and vm.graphics.did_iup_y
    var axis = vm.graphics.freedom_axis
    var fv = vm.graphics.freedom_vector
    var fdotp = vm.graphics.fdotp
    if zone == ZONE_TWILIGHT:
        _move_point_in(vm.twilight, index, distance, back_compat, post_iup, axis, fv, fdotp)
    else:
        _move_point_in(vm.glyph, index, distance, back_compat, post_iup, axis, fv, fdotp)


def _move_point_in(
    mut z: Zone,
    index: Int,
    distance: Int32,
    back_compat: Bool,
    post_iup: Bool,
    axis: Int,
    fv: PointI32,
    fdotp: Int32,
) raises HintError:
    if index < 0 or index >= len(z.cur) or index >= len(z.tags):
        raise HintError(HE_INVALID_POINT_INDEX, index)
    if axis == AXIS_X:
        if not back_compat:
            z.cur[index].x = wadd(z.cur[index].x, distance)
        z.touch(index, AXIS_X)
    elif axis == AXIS_Y:
        if not post_iup:
            z.cur[index].y = wadd(z.cur[index].y, distance)
        z.touch(index, AXIS_Y)
    else:
        if fv.x != 0:
            if not back_compat:
                z.cur[index].x = wadd(z.cur[index].x, _mul_div_fv(distance, fv.x, fdotp))
            z.touch(index, AXIS_X)
        if fv.y != 0:
            if not post_iup:
                z.cur[index].y = wadd(z.cur[index].y, _mul_div_fv(distance, fv.y, fdotp))
            z.touch(index, AXIS_Y)


def move_zp2_point(mut vm: Vm, index: Int, dx: Int32, dy: Int32, do_touch: Bool) raises HintError:
    var back_compat = vm.graphics.backward_compatibility
    var post_iup = back_compat and vm.graphics.did_iup_x and vm.graphics.did_iup_y
    var fv = vm.graphics.freedom_vector
    var zp2 = vm.graphics.zp2
    if zp2 == ZONE_TWILIGHT:
        _move_zp2_in(vm.twilight, index, dx, dy, do_touch, back_compat, post_iup, fv)
    else:
        _move_zp2_in(vm.glyph, index, dx, dy, do_touch, back_compat, post_iup, fv)


def _move_zp2_in(
    mut z: Zone,
    index: Int,
    dx: Int32,
    dy: Int32,
    do_touch: Bool,
    back_compat: Bool,
    post_iup: Bool,
    fv: PointI32,
) raises HintError:
    if index < 0 or index >= len(z.cur) or index >= len(z.tags):
        raise HintError(HE_INVALID_POINT_INDEX, index)
    if fv.x != 0:
        if not back_compat:
            z.cur[index].x = wadd(z.cur[index].x, dx)
        if do_touch:
            z.touch(index, AXIS_X)
    if fv.y != 0:
        if not post_iup:
            z.cur[index].y = wadd(z.cur[index].y, dy)
        if do_touch:
            z.touch(index, AXIS_Y)


def point_displacement(vm: Vm, op: UInt8) raises HintError -> PointDisp:
    var zone: Int
    var point_ix: Int
    if (op & 1) != 0:
        zone = vm.graphics.zp0
        point_ix = vm.graphics.rp1
    else:
        zone = vm.graphics.zp1
        point_ix = vm.graphics.rp2
    var cur = vm.zone_point(zone, point_ix)
    var orig = vm.zone_original(zone, point_ix)
    var dist = graphics_project(vm.graphics, cur, orig)
    var fv = vm.graphics.freedom_vector
    var fdotp = vm.graphics.fdotp
    return PointDisp(zone, point_ix, mul_div(dist, fv.x, fdotp), mul_div(dist, fv.y, fdotp))


def op_gc(mut vm: Vm, op: UInt8) raises HintError:
    """`GC`: gets the current (or original) coordinate projected on the vector."""
    var p = Int(vm.pop())
    var zp2 = vm.graphics.zp2
    if not vm.graphics.pedantic and not vm.in_bounds(zp2, p):
        vm.push(0)
        return
    var val: Int32
    if (op & 1) != 0:
        val = graphics_dual_project(vm.graphics, vm.zone_original(zp2, p), Point26(0, 0))
    else:
        val = graphics_project(vm.graphics, vm.zone_point(zp2, p), Point26(0, 0))
    vm.push(val)


def op_scfs(mut vm: Vm) raises HintError:
    """`SCFS`: moves a point so its projection equals the given value."""
    var value = vm.pop()
    var p = Int(vm.pop())
    var zp2 = vm.graphics.zp2
    var proj = graphics_project(vm.graphics, vm.zone_point(zp2, p), Point26(0, 0))
    move_point(vm, zp2, p, wsub(value, proj))
    if zp2 == ZONE_TWILIGHT:
        var cur = vm.twilight.point(p)
        vm.zone_set_original(ZONE_TWILIGHT, p, cur)


def op_md(mut vm: Vm, op: UInt8) raises HintError:
    """`MD`: measures the distance between two points (grid-fitted or original)."""
    var p1 = Int(vm.pop())
    var p2 = Int(vm.pop())
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    if not vm.graphics.pedantic and (not vm.in_bounds(zp0, p2) or not vm.in_bounds(zp1, p1)):
        vm.push(0)
        return
    var dist: Int32
    if (op & 1) != 0:
        dist = graphics_project(vm.graphics, vm.zone_point(zp0, p2), vm.zone_point(zp1, p1))
    elif zp0 == ZONE_TWILIGHT or zp1 == ZONE_TWILIGHT:
        dist = graphics_dual_project(
            vm.graphics, vm.zone_original(zp0, p2), vm.zone_original(zp1, p1)
        )
    else:
        var d = graphics_dual_project_unscaled(
            vm.graphics, vm.zone_unscaled(zp0, p2), vm.zone_unscaled(zp1, p1)
        )
        dist = mul_16dot16(d, graphics_unscaled_to_pixels(vm.graphics))
    vm.push(dist)


def op_mppem(mut vm: Vm) raises HintError:
    vm.push(vm.graphics.retained.ppem)


def op_mps(mut vm: Vm) raises HintError:
    vm.push(wmul(vm.graphics.retained.ppem, 64))


def op_mdap(mut vm: Vm, op: UInt8) raises HintError:
    """`MDAP`: moves a point to the rounded projection (or leaves it unrounded)."""
    var p = Int(vm.pop())
    var zp0 = vm.graphics.zp0
    if not vm.graphics.pedantic and not vm.in_bounds(zp0, p):
        vm.graphics.rp0 = p
        vm.graphics.rp1 = p
        return
    var dist: Int32 = 0
    if (op & 1) != 0:
        var cur = graphics_project(vm.graphics, vm.zone_point(zp0, p), Point26(0, 0))
        dist = wsub(vm.graphics.round_state.round(cur), cur)
    move_point(vm, zp0, p, dist)
    vm.graphics.rp0 = p
    vm.graphics.rp1 = p


def op_miap(mut vm: Vm, op: UInt8) raises HintError:
    """`MIAP`: moves a point to a CVT distance, with optional cut-in and rounding."""
    var cvt_ix = Int(vm.pop())
    var p = Int(vm.pop())
    if cvt_ix < 0 or cvt_ix >= len(vm.cvt):
        raise HintError(HE_INVALID_CVT_INDEX, cvt_ix)
    var dist = vm.cvt[cvt_ix]
    var zp0 = vm.graphics.zp0
    if zp0 == ZONE_TWILIGHT:
        var fv = vm.graphics.freedom_vector
        var orig = Point26(mul14(dist, fv.x), mul14(dist, fv.y))
        vm.zone_set_original(ZONE_TWILIGHT, p, orig)
        vm.zone_set_point(ZONE_TWILIGHT, p, orig)
    var orig_dist = graphics_project(vm.graphics, vm.zone_point(zp0, p), Point26(0, 0))
    if (op & 1) != 0:
        if _wabs(wsub(dist, orig_dist)) > vm.graphics.retained.control_value_cutin:
            dist = orig_dist
        dist = vm.graphics.round_state.round(dist)
    move_point(vm, zp0, p, wsub(dist, orig_dist))
    vm.graphics.rp0 = p
    vm.graphics.rp1 = p


def _wabs(x: Int32) -> Int32:
    if x >= 0:
        return x
    return wneg(x)


def op_mdrp(mut vm: Vm, op: UInt8) raises HintError:
    """`MDRP`: moves a point relative to rp0 with single-width, rounding and min-distance rules."""
    var p = Int(vm.pop())
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var rp0 = vm.graphics.rp0
    if not vm.graphics.pedantic and (not vm.in_bounds(zp1, p) or not vm.in_bounds(zp0, rp0)):
        vm.graphics.rp1 = rp0
        vm.graphics.rp2 = p
        if (op & 16) != 0:
            vm.graphics.rp0 = p
        return
    var orig_dist: Int32
    if zp0 == ZONE_TWILIGHT or zp1 == ZONE_TWILIGHT:
        orig_dist = graphics_dual_project(
            vm.graphics, vm.zone_original(zp1, p), vm.zone_original(zp0, rp0)
        )
    else:
        var d = graphics_dual_project_unscaled(
            vm.graphics, vm.zone_unscaled(zp1, p), vm.zone_unscaled(zp0, rp0)
        )
        orig_dist = mul_16dot16(d, graphics_unscaled_to_pixels(vm.graphics))
    var cutin = vm.graphics.retained.single_width_cutin
    var sw = vm.graphics.retained.single_width
    if cutin > 0 and orig_dist < sat_add(sw, cutin) and orig_dist > sat_sub(sw, cutin):
        orig_dist = sw if orig_dist >= 0 else wneg(sw)
    var dist = orig_dist
    if (op & 4) != 0:
        dist = vm.graphics.round_state.round(orig_dist)
    if (op & 8) != 0:
        dist = clamp_min_dist(dist, orig_dist, vm.graphics.retained.min_distance)
    var cur_dist = graphics_project(
        vm.graphics, vm.zone_point(zp1, p), vm.zone_point(zp0, rp0)
    )
    move_point(vm, zp1, p, wsub(dist, cur_dist))
    vm.graphics.rp1 = rp0
    vm.graphics.rp2 = p
    if (op & 16) != 0:
        vm.graphics.rp0 = p


def sat_add(a: Int32, b: Int32) -> Int32:
    """`i32::saturating_add`."""
    var v = Int64(a) + Int64(b)
    if v > 2147483647:
        return 2147483647
    if v < -2147483648:
        return -2147483648
    return Int32(v)


def sat_sub(a: Int32, b: Int32) -> Int32:
    """`i32::saturating_sub`."""
    var v = Int64(a) - Int64(b)
    if v > 2147483647:
        return 2147483647
    if v < -2147483648:
        return -2147483648
    return Int32(v)


def op_mirp(mut vm: Vm, op: UInt8) raises HintError:
    """`MIRP`: moves a point relative to rp0 using a CVT distance."""
    var raw_n = vm.pop()
    var p = Int(vm.pop())
    # Rust `raw_n.wrapping_add(1) as usize`: negative results model huge unsigned values.
    var n = Int(wadd(raw_n, 1))
    var n_huge = n < 0
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var rp0 = vm.graphics.rp0
    if (
        not vm.graphics.pedantic
        and (not vm.in_bounds(zp1, p) or not vm.in_bounds(zp0, rp0) or n_huge or n > len(vm.cvt))
    ):
        vm.graphics.rp1 = rp0
        if (op & 16) != 0:
            vm.graphics.rp0 = p
        vm.graphics.rp2 = p
        return
    var cvt_dist: Int32
    if n == 0 and not n_huge:
        if vm.graphics.pedantic:
            raise HintError(HE_INVALID_CVT_INDEX, Int(raw_n))
        cvt_dist = 0
    else:
        if n_huge or n - 1 >= len(vm.cvt):
            raise HintError(HE_INVALID_CVT_INDEX, n - 1)
        cvt_dist = vm.cvt[n - 1]
    var cutin = vm.graphics.retained.single_width_cutin
    var sw = vm.graphics.retained.single_width
    if _wabs(wsub(cvt_dist, sw)) < cutin:
        cvt_dist = sw if cvt_dist >= 0 else wneg(sw)
    if zp1 == ZONE_TWILIGHT:
        var fv = vm.graphics.freedom_vector
        var base = vm.zone_original(zp0, rp0)
        var pt = Point26(
            wadd(base.x, mul_16dot16(cvt_dist, fv.x)),
            wadd(base.y, mul_16dot16(cvt_dist, fv.y)),
        )
        vm.zone_set_original(ZONE_TWILIGHT, p, pt)
        vm.zone_set_point(ZONE_TWILIGHT, p, pt)
    var orig_dist = graphics_dual_project(
        vm.graphics, vm.zone_original(zp1, p), vm.zone_original(zp0, rp0)
    )
    var cur_dist = graphics_project(vm.graphics, vm.zone_point(zp1, p), vm.zone_point(zp0, rp0))
    if vm.graphics.retained.auto_flip and (orig_dist ^ cvt_dist) < 0:
        cvt_dist = wneg(cvt_dist)
    var dist: Int32
    if (op & 4) != 0:
        if zp0 == zp1 and _wabs(wsub(cvt_dist, orig_dist)) > vm.graphics.retained.control_value_cutin:
            cvt_dist = orig_dist
        dist = vm.graphics.round_state.round(cvt_dist)
    else:
        dist = cvt_dist
    if (op & 8) != 0:
        dist = clamp_min_dist(dist, orig_dist, vm.graphics.retained.min_distance)
    move_point(vm, zp1, p, wsub(dist, cur_dist))
    vm.graphics.rp1 = rp0
    if (op & 16) != 0:
        vm.graphics.rp0 = p
    vm.graphics.rp2 = p


def op_shp(mut vm: Vm, op: UInt8) raises HintError:
    """`SHP`: shifts points by the displacement of rp1 or rp2 (loop counter times)."""
    var disp = point_displacement(vm, op)
    var count = Int(vm.graphics.loop_counter)
    vm.graphics.loop_counter = 1
    vm.charge_items(count)
    for _ in range(count):
        var p = Int(vm.pop())
        move_zp2_point(vm, p, disp.dx, disp.dy, True)


def op_shc(mut vm: Vm, op: UInt8) raises HintError:
    """`SHC`: shifts all points of a contour."""
    var contour_ix = Int(vm.pop())
    var zp2 = vm.graphics.zp2
    var ncont = len(vm.zone_contours(zp2))
    if not vm.graphics.pedantic and (contour_ix < 0 or contour_ix >= ncont):
        return
    var disp = point_displacement(vm, op)
    var start = 0
    if contour_ix != 0:
        start = Int(vm.zone_contour(zp2, contour_ix - 1)) + 1
    var end: Int
    if zp2 == ZONE_TWILIGHT:
        end = vm.twilight.len()
    else:
        end = Int(vm.zone_contour(zp2, contour_ix)) + 1
    vm.charge_items(end - start if end > start else 0)
    for i in range(start, end):
        if disp.zone != zp2 or disp.point_ix != i:
            move_zp2_point(vm, i, disp.dx, disp.dy, True)


def op_shz(mut vm: Vm, op: UInt8) raises HintError:
    """`SHZ`: shifts all points of zone zp2 (or of a contour-zone) by a displacement."""
    _ = zone_id_from_i32(vm.pop())
    var disp = point_displacement(vm, op)
    var zp2 = vm.graphics.zp2
    var end: Int
    if zp2 == ZONE_TWILIGHT:
        end = vm.twilight.len()
    else:
        var cs = vm.zone_contours(zp2)
        if len(cs) > 0:
            end = Int(cs[len(cs) - 1]) + 1
        else:
            end = 0
    vm.charge_items(end)
    for i in range(end):
        if disp.zone != zp2 or disp.point_ix != i:
            move_zp2_point(vm, i, disp.dx, disp.dy, False)


def op_shpix(mut vm: Vm) raises HintError:
    """`SHPIX`: shifts points by a pixel amount along the freedom vector."""
    var in_twilight = vm.graphics.zp0 == ZONE_TWILIGHT or vm.graphics.zp1 == ZONE_TWILIGHT or vm.graphics.zp2 == ZONE_TWILIGHT
    var amount = vm.pop()
    var dx = mul14(amount, vm.graphics.freedom_vector.x)
    var dy = mul14(amount, vm.graphics.freedom_vector.y)
    var count = Int(vm.graphics.loop_counter)
    vm.graphics.loop_counter = 1
    vm.charge_items(count)
    var back_compat = vm.graphics.backward_compatibility
    var did_iup = vm.graphics.did_iup_x and vm.graphics.did_iup_y
    var is_comp_y = vm.graphics.is_composite and vm.graphics.freedom_vector.y != 0
    var zp2 = vm.graphics.zp2
    for _ in range(count):
        var p = Int(vm.pop())
        if back_compat:
            var touched_y = vm.zone_is_touched(zp2, p, AXIS_Y)
            if in_twilight or (not did_iup and (is_comp_y or touched_y)):
                move_zp2_point(vm, p, dx, dy, True)
        else:
            move_zp2_point(vm, p, dx, dy, True)


def op_msirp(mut vm: Vm, op: UInt8) raises HintError:
    """`MSIRP`: moves a point to a distance from rp0."""
    var dist = vm.pop()
    var p = Int(vm.pop())
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var rp0 = vm.graphics.rp0
    if not vm.graphics.pedantic and (not vm.in_bounds(zp1, p) or not vm.in_bounds(zp0, rp0)):
        return
    if zp1 == ZONE_TWILIGHT:
        var base = vm.zone_original(zp0, rp0)
        vm.zone_set_original(ZONE_TWILIGHT, p, base)
        move_original(vm, ZONE_TWILIGHT, p, dist)
        var moved = vm.zone_original(ZONE_TWILIGHT, p)
        vm.zone_set_point(ZONE_TWILIGHT, p, moved)
    var d = graphics_project(vm.graphics, vm.zone_point(zp1, p), vm.zone_point(zp0, rp0))
    move_point(vm, zp1, p, wsub(dist, d))
    vm.graphics.rp1 = rp0
    vm.graphics.rp2 = p
    if (op & 1) != 0:
        vm.graphics.rp0 = p


def op_alignrp(mut vm: Vm) raises HintError:
    """`ALIGNRP`: aligns points to rp0 (loop counter times)."""
    var count = Int(vm.graphics.loop_counter)
    vm.graphics.loop_counter = 1
    vm.charge_items(count)
    var zp0 = vm.graphics.zp0
    var zp1 = vm.graphics.zp1
    var rp0 = vm.graphics.rp0
    for _ in range(count):
        var p = Int(vm.pop())
        var dist = graphics_project(vm.graphics, vm.zone_point(zp1, p), vm.zone_point(zp0, rp0))
        move_point(vm, zp1, p, wneg(dist))


def clamp_min_dist(dist: Int32, orig: Int32, min_dist: Int32) -> Int32:
    if orig >= 0:
        if dist < min_dist:
            return min_dist
        return dist
    if dist > wneg(min_dist):
        return wneg(min_dist)
    return dist
