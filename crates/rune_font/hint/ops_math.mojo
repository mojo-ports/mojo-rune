# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/ops_math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType arithmetic, logic, rounding, projection-vector, and graphics-state opcodes.

Deviations:
- Rust closures passed to `unary`/`binary` are written out per opcode (no closures in Mojo 1.3).
  `binary` pops `b` then `a`, as Rust does.
- All i32 wrapping ops use `wadd`/`wsub`/`wneg`/`wabs` from `math.mojo` (no `&+` in Mojo 1.3).
- `op_sloop` uses `min(n, 0xFFFF)` on the unsigned value (n >= 0 here).
"""
from rune_font.hint.error import *
from rune_font.hint.math import *
from rune_font.hint.state import *
from rune_font.hint.zone import *


def _pop2(mut vm: Vm) raises HintError -> Tuple[Int32, Int32]:
    """Pops `b` (top) then `a`, returns `(a, b)`."""
    var b = vm.pop()
    var a = vm.pop()
    return (a, b)


def _wabs32(x: Int32) -> Int32:
    if x >= 0:
        return x
    return wneg(x)


def op_lt(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] < ab[1] else 0))


def op_lteq(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] <= ab[1] else 0))


def op_gt(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] > ab[1] else 0))


def op_gteq(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] >= ab[1] else 0))


def op_eq(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] == ab[1] else 0))


def op_neq(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if ab[0] != ab[1] else 0))


def op_odd(mut vm: Vm) raises HintError:
    var e = vm.pop()
    var r = graphics_round(vm.graphics.round_state, e)
    vm.push(Int32(1 if (r & 127) == 64 else 0))


def op_even(mut vm: Vm) raises HintError:
    var e = vm.pop()
    var r = graphics_round(vm.graphics.round_state, e)
    vm.push(Int32(1 if (r & 127) == 0 else 0))


def graphics_round(rs: RoundState, d: Int32) -> Int32:
    return rs.round(d)


def op_and(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if (ab[0] != 0 and ab[1] != 0) else 0))


def op_or(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(Int32(1 if (ab[0] != 0 or ab[1] != 0) else 0))


def op_not(mut vm: Vm) raises HintError:
    var e = vm.pop()
    vm.push(Int32(1 if e == 0 else 0))


def op_add(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(wadd(ab[0], ab[1]))


def op_sub(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(wsub(ab[0], ab[1]))


def op_div(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    if ab[1] == 0:
        raise HintError(HE_DIVIDE_BY_ZERO, 0)
    vm.push(mul_div_no_round(ab[0], 64, ab[1]))


def op_mul(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(mul_div(ab[0], ab[1], 64))


def op_abs(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.push(_wabs32(n))


def op_neg(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.push(wneg(n))


def op_floor(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.push(floor_26(n))


def op_ceiling(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.push(ceil_26(n))


def op_max(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(ab[0] if ab[0] >= ab[1] else ab[1])


def op_min(mut vm: Vm) raises HintError:
    var ab = _pop2(vm)
    vm.push(ab[0] if ab[0] <= ab[1] else ab[1])


def op_round(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.push(vm.graphics.round_state.round(n))


def op_rtg(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_GRID


def op_rthg(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_HALF_GRID


def op_rtdg(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_DOUBLE_GRID


def op_rdtg(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_DOWN_TO_GRID


def op_rutg(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_UP_TO_GRID


def op_roff(mut vm: Vm):
    vm.graphics.round_state.mode = ROUND_OFF


def op_sround(mut vm: Vm, is_45: Bool) raises HintError:
    var selector = vm.pop()
    vm.graphics.round_state.set_super(selector, is_45)


def op_svtca(mut vm: Vm, op: UInt8) raises HintError:
    """`SVTCA`: sets projection and/or freedom vectors to the X or Y axis."""
    var x = (Int32(op) & 1) << 14
    var y = x ^ ONE_14
    var v = PointI32(x, y)
    if op < 4:
        vm.graphics.proj_vector = v
        vm.graphics.dual_proj_vector = v
    if (op & 2) == 0:
        vm.graphics.freedom_vector = v
    graphics_update_projection_state(vm.graphics)


def line_vector(p1: Point26, p2: Point26, parallel: Bool) -> PointI32:
    var a = wsub(p1.x, p2.x)
    var b = wsub(p1.y, p2.y)
    if a == 0 and b == 0:
        a = ONE_14
    elif not parallel:
        var prev_b = b
        b = a
        a = wneg(prev_b)
    return normalize14(a, b)


def op_svtl(mut vm: Vm, op: UInt8) raises HintError:
    """`SVTL`: sets projection (or freedom) vector along the line between two points."""
    var index1 = Int(vm.pop())
    var index2 = Int(vm.pop())
    var parallel = (op & 1) == 0
    var p1 = vm.zone_point(vm.graphics.zp1, index2)
    var p2 = vm.zone_point(vm.graphics.zp2, index1)
    var v = line_vector(p1, p2, parallel)
    if op < 8:
        vm.graphics.proj_vector = v
        vm.graphics.dual_proj_vector = v
    else:
        vm.graphics.freedom_vector = v
    graphics_update_projection_state(vm.graphics)


def op_sdpvtl(mut vm: Vm, op: UInt8) raises HintError:
    """`SDPVTL`: sets dual and projection vectors from original and current points."""
    var index1 = Int(vm.pop())
    var index2 = Int(vm.pop())
    var parallel = (op & 1) == 0
    var o1 = vm.zone_original(vm.graphics.zp1, index2)
    var o2 = vm.zone_original(vm.graphics.zp2, index1)
    var c1 = vm.zone_point(vm.graphics.zp1, index2)
    var c2 = vm.zone_point(vm.graphics.zp2, index1)
    vm.graphics.dual_proj_vector = line_vector(o1, o2, parallel)
    vm.graphics.proj_vector = line_vector(c1, c2, parallel)
    graphics_update_projection_state(vm.graphics)


def _i16_of(v: Int32) -> Int32:
    return Int32(Int16(v))


def op_spvfs(mut vm: Vm) raises HintError:
    var y = _i16_of(vm.pop())
    var x = _i16_of(vm.pop())
    var v: PointI32
    if x == 0 and y == 0:
        v = vm.graphics.proj_vector
    else:
        v = normalize14(x, y)
    vm.graphics.proj_vector = v
    vm.graphics.dual_proj_vector = v
    graphics_update_projection_state(vm.graphics)


def op_sfvfs(mut vm: Vm) raises HintError:
    var y = _i16_of(vm.pop())
    var x = _i16_of(vm.pop())
    var v: PointI32
    if x == 0 and y == 0:
        v = vm.graphics.freedom_vector
    else:
        v = normalize14(x, y)
    vm.graphics.freedom_vector = v
    graphics_update_projection_state(vm.graphics)


def op_gpv(mut vm: Vm) raises HintError:
    var v = vm.graphics.proj_vector
    vm.push(v.x)
    vm.push(v.y)


def op_gfv(mut vm: Vm) raises HintError:
    var v = vm.graphics.freedom_vector
    vm.push(v.x)
    vm.push(v.y)


def op_sfvtpv(mut vm: Vm):
    vm.graphics.freedom_vector = vm.graphics.proj_vector
    graphics_update_projection_state(vm.graphics)


def op_srp0(mut vm: Vm) raises HintError:
    vm.graphics.rp0 = Int(vm.pop())


def op_srp1(mut vm: Vm) raises HintError:
    vm.graphics.rp1 = Int(vm.pop())


def op_srp2(mut vm: Vm) raises HintError:
    vm.graphics.rp2 = Int(vm.pop())


def _zone_from(v: Int32) raises HintError -> Int:
    return zone_id_from_i32(v)


def op_szp0(mut vm: Vm) raises HintError:
    vm.graphics.zp0 = _zone_from(vm.pop())


def op_szp1(mut vm: Vm) raises HintError:
    vm.graphics.zp1 = _zone_from(vm.pop())


def op_szp2(mut vm: Vm) raises HintError:
    vm.graphics.zp2 = _zone_from(vm.pop())


def op_szps(mut vm: Vm) raises HintError:
    var zp = _zone_from(vm.pop())
    vm.graphics.zp0 = zp
    vm.graphics.zp1 = zp
    vm.graphics.zp2 = zp


def op_sloop(mut vm: Vm) raises HintError:
    var n = vm.pop()
    if n < 0:
        raise HintError(HE_NEGATIVE_LOOP_COUNTER, 0)
    vm.graphics.loop_counter = UInt32(n) if n < 0xFFFF else UInt32(0xFFFF)


def op_smd(mut vm: Vm) raises HintError:
    vm.graphics.retained.min_distance = vm.pop()


def op_scvtci(mut vm: Vm) raises HintError:
    vm.graphics.retained.control_value_cutin = vm.pop()


def op_sswci(mut vm: Vm) raises HintError:
    vm.graphics.retained.single_width_cutin = vm.pop()


def op_ssw(mut vm: Vm) raises HintError:
    var n = vm.pop()
    vm.graphics.retained.single_width = mul_16dot16(n, vm.graphics.retained.scale)


def op_sangw(mut vm: Vm) raises HintError:
    _ = vm.pop()


def op_sdb(mut vm: Vm) raises HintError:
    vm.graphics.retained.delta_base = UInt16(Int(vm.pop()) & 0xFFFF)


def op_sds(mut vm: Vm) raises HintError:
    var n = vm.pop()
    if n < 0 or n > 6:
        raise HintError(HE_INVALID_STACK_VALUE, Int(n))
    vm.graphics.retained.delta_shift = UInt16(n)


def op_flippt(mut vm: Vm) raises HintError:
    """`FLIPPT`: toggles on/off-curve flags for `loop_counter` points taken from the stack."""
    var count = Int(vm.graphics.loop_counter)
    vm.graphics.loop_counter = 1
    vm.charge_items(count)
    if vm.graphics.backward_compatibility and vm.graphics.did_iup_x and vm.graphics.did_iup_y:
        for _ in range(count):
            _ = vm.pop()
        return
    for _ in range(count):
        var p = Int(vm.pop())
        vm.glyph.flip_on_curve(p)


def op_fliprg(mut vm: Vm, on: Bool) raises HintError:
    """`FLIPRGON` / `FLIPRGOFF`: sets on-curve flags on a point range."""
    var raw_high = vm.pop()
    var raw_low = vm.pop()
    if vm.graphics.backward_compatibility and vm.graphics.did_iup_x and vm.graphics.did_iup_y:
        return
    if raw_low < 0 or raw_high < 0 or raw_low > raw_high:
        raise HintError(HE_INVALID_POINT_INDEX, Int(raw_low))
    var low = Int(raw_low)
    var end = Int(raw_high) + 1
    if end > len(vm.glyph.tags):
        raise HintError(HE_INVALID_POINT_INDEX, low)
    vm.charge_items(end - low)
    vm.glyph.set_on_curve(low, end, on)
