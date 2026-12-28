# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/eval.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WGSL compile-time constant expression evaluator and validator.

Closure and borrow replacements (see shared_types_103_3.mojo for the shared records):
- upstream `F16Lookup::Types(&HashMap<&str, Type>)` becomes a `Set[String]` of the names whose
  type is f16, built by the caller from the same table.
- upstream `locals: &[(&str, Binding)]` becomes `List[LocalConst]`: one entry per local binding
  visible at the call site, carrying the same const state, value and f16 flag.
- upstream `ConstEnv` borrows its tables; here it owns copies (Dict/Set are value types in Mojo)."""

from std.collections import Dict, Set
from std.math import isfinite, trunc

from rune_wgsl.ast import BinOp, Expr, Literal, TemplateArg, TypeExpr, UnOp
from rune_wgsl.check.shared_types_103_3 import (
    ConstValue,
    MAX_CHECK_DEPTH,
    Scalar,
    StructLayout,
    Type,
    parse_mat_alias,
    parse_mat_dims,
    try_i32_from_int,
    try_u32,
)
from rune_wgsl.lexer import Span, WgslError
from std.memory import bitcast


comptime F16_MAX: Float64 = 65504.0


enum ConstState(Copyable, ImplicitlyCopyable, Equatable):
    """Const status of a local binding (upstream Binding.const_val: None / Some(None) / Some(Some))."""

    case NotConst
    case Opaque
    case Known


@fieldwise_init
struct LocalConst(Copyable, ImplicitlyCopyable, Movable):
    """One local binding as seen by the evaluator."""

    var name: String
    var state: ConstState
    var value: Optional[ConstValue]
    var is_f16: Bool


@fieldwise_init
struct CV(Copyable, ImplicitlyCopyable, Movable):
    """(value, is_f16) pair returned by the evaluator (upstream tuple)."""

    var v: ConstValue
    var f16: Bool


@fieldwise_init
struct ScalarEnv(Copyable, Movable):
    """Upstream ScalarLookup: module consts, visible locals, and the f16 name set."""

    var consts: Dict[String, ConstValue]
    var locals: List[LocalConst]
    var f16_names: Set[String]


@fieldwise_init
struct ConstEnv(Copyable, Movable):
    """Upstream ConstEnv. `has_overrides` mirrors `overrides: Option<&HashSet>`."""

    var scalars: ScalarEnv
    var composite_consts: Set[String]
    var has_overrides: Bool
    var overrides: Set[String]
    var structs: Dict[String, StructLayout]
    var aliases: Dict[String, Type]
    var span: Span


def _suffix_is(suf: Optional[String], c: String) -> Bool:
    if suf:
        return suf.value() == c
    return False


def _hint_name(hint: Optional[TypeExpr]) -> String:
    """Name of a `TypeExpr::Named` hint; empty for absent or template hints."""
    if not hint:
        return ""
    match hint.value():
        case TypeExpr.Named(n):
            return n
        case _:
            return ""


def _trunc_i32(v: Int) -> Int32:
    """Rust `as i32` on an i64: keep the low 32 bits."""
    var u = v & 0xFFFFFFFF
    if u >= 0x80000000:
        return Int32(u - 0x100000000)
    return Int32(u)


def _trunc_u32(v: Int) -> UInt32:
    """Rust `as u32` on an i64: keep the low 32 bits."""
    return UInt32(v & 0xFFFFFFFF)


def _sat_u32(x: Float64) -> UInt32:
    """Rust saturating `f64 as u32` for finite inputs."""
    if x <= 0.0:
        return 0
    if x >= 4294967295.0:
        return 4294967295
    return UInt32(Int(x))


def _sat_i32(x: Float64) -> Int32:
    """Rust saturating `f64 as i32` for finite inputs."""
    if x <= -2147483648.0:
        return -2147483648
    if x >= 2147483647.0:
        return 2147483647
    return Int32(Int(x))


# ---- IEEE binary16 rounding (direct f64 -> f16, ties-to-even) ----


def f64_to_f16_bits(v: Float64) -> UInt16:
    var b = bitcast[DType.uint64](v)
    var sign = UInt16((b >> 48) & 0x8000)
    var exp = Int((b >> 52) & 0x7FF)
    var mant = b & 0x000FFFFFFFFFFFFF
    if exp == 0x7FF:
        if mant == 0:
            return sign | 0x7C00
        return sign | 0x7E00
    var e = exp - 1008  # rebias binary64 (1023) to binary16 (15)
    var h_exp: UInt32
    var h_mant: UInt32
    if e >= 31:
        h_exp = 31
        h_mant = 0
    elif e > 0:
        var m = _rne(mant, 42)
        h_exp = UInt32(e) + (m >> 10)
        h_mant = m & 0x3FF
    elif e >= -10:
        var m = _rne(mant | (UInt64(1) << 52), UInt64(43 - e))
        h_exp = m >> 10
        h_mant = m & 0x3FF
    else:
        h_exp = 0
        h_mant = 0
    if h_exp >= 31:
        return sign | 0x7C00
    return sign | (UInt16(h_exp) << 10) | UInt16(h_mant)


def _rne(sig: UInt64, sh: UInt64) -> UInt32:
    var q = UInt32(sig >> sh)
    var r = sig & ((UInt64(1) << sh) - 1)
    var half = UInt64(1) << (sh - 1)
    var bump: UInt32 = 0
    if r > half or (r == half and (q & 1) != 0):
        bump = 1
    return q + bump


def f16_bits_to_f32(bits: UInt16) -> Float32:
    """Losslessly widens an IEEE-754 binary16 bit pattern to f32."""
    var sign = UInt32(bits & 0x8000) << 16
    var h_exp = UInt32((bits >> 10) & 0x1F)
    var h_mant = UInt32(bits & 0x3FF)
    var out: UInt32
    if h_exp == 31:
        if h_mant == 0:
            out = sign | 0x7F800000
        else:
            out = sign | 0x7FC00000
    elif h_exp == 0 and h_mant == 0:
        out = sign
    elif h_exp == 0:
        var sh: UInt32 = 0
        while ((h_mant << sh) & 0x400) == 0:
            sh += 1
        out = sign | ((113 - sh) << 23) | (((h_mant << sh) & 0x3FF) << 13)
    else:
        out = sign | ((h_exp + 112) << 23) | (h_mant << 13)
    return bitcast[DType.float32](out)


def round_to_f16(v: Float64) -> Float32:
    """Rounds `v` directly to binary16 and widens to f32."""
    return f16_bits_to_f32(f64_to_f16_bits(v))


def checked_const_float(v: Float64, ty: String, span: Span) raises WgslError -> ConstValue:
    var f32_ok = isfinite(Float32(v))
    if not isfinite(v) or not f32_ok or (ty == "f16" and abs(v) > F16_MAX):
        raise WgslError.at(span, "const " + ty + " value out of range or non-finite")
    if ty == "f16":
        return ConstValue.F32(round_to_f16(v))
    return ConstValue.F32(Float32(v))


# ---- checked 64-bit integer arithmetic (upstream i64 checked_* ops) ----

comptime I64_MAX: Int = 9223372036854775807
comptime I64_MIN: Int = -9223372036854775808


def _ck_add(a: Int, b: Int) -> Optional[Int]:
    if b > 0 and a > I64_MAX - b:
        return None
    if b < 0 and a < I64_MIN - b:
        return None
    return a + b


def _ck_sub(a: Int, b: Int) -> Optional[Int]:
    if b < 0 and a > I64_MAX + b:
        return None
    if b > 0 and a < I64_MIN + b:
        return None
    return a - b


def _ck_mul(a: Int, b: Int) -> Optional[Int]:
    if a == 0 or b == 0:
        return 0
    if a == -1:
        if b == I64_MIN:
            return None
        return -b
    if b == -1:
        if a == I64_MIN:
            return None
        return -a
    var r = a * b
    if r // a != b:
        return None
    return r


def _floor_to_trunc_div(a: Int, b: Int) -> Int:
    """Truncating quotient from floor division (Rust `/` on i64)."""
    var q = a // b
    var r = a - q * b
    if r != 0 and ((a < 0) != (b < 0)):
        return q + 1
    return q


def _ck_div(a: Int, b: Int) -> Optional[Int]:
    if b == 0:
        return None
    if a == I64_MIN and b == -1:
        return None
    return _floor_to_trunc_div(a, b)


def _ck_rem(a: Int, b: Int) -> Optional[Int]:
    if b == 0:
        return None
    if a == I64_MIN and b == -1:
        return None
    return a - _floor_to_trunc_div(a, b) * b


def _ck_shl(a: Int, s: Int) -> Optional[Int]:
    var r = a << s
    if (r >> s) != a:
        return None
    return r


# ---- evaluator core ----


def scalar_zero(callee: String) -> ConstValue:
    if callee == "u32":
        return ConstValue.U32(0)
    if callee == "i32":
        return ConstValue.I32(0)
    if callee == "f32" or callee == "f16":
        return ConstValue.F32(0.0)
    return ConstValue.Bool(False)


def is_scalar_ctor(callee: String) -> Bool:
    return callee == "bool" or callee == "i32" or callee == "u32" or callee == "f32" or callee == "f16"


def apply_hint(val: ConstValue, hint: Optional[TypeExpr], span: Span) raises WgslError -> ConstValue:
    var n = _hint_name(hint)
    if n == "u32":
        match val:
            case ConstValue.U32(_):
                return val
            case ConstValue.AbstractInt(v):
                var u = try_u32(v)
                if not u:
                    raise WgslError.at(span, "const value " + String(v) + " out of u32 range")
                return ConstValue.U32(u.value())
            case _:
                raise WgslError.at(span, "const initializer type mismatch: expected u32")
    if n == "i32":
        match val:
            case ConstValue.I32(_):
                return val
            case ConstValue.AbstractInt(v):
                var i = try_i32_from_int(v)
                if not i:
                    raise WgslError.at(span, "const value " + String(v) + " out of i32 range")
                return ConstValue.I32(i.value())
            case _:
                raise WgslError.at(span, "const initializer type mismatch: expected i32")
    if n == "f32" or n == "f16":
        match val:
            case ConstValue.F32(v):
                return checked_const_float(Float64(v), n, span)
            case ConstValue.AbstractFloat(v):
                return checked_const_float(v, n, span)
            case ConstValue.AbstractInt(v):
                return checked_const_float(Float64(v), n, span)
            case _:
                raise WgslError.at(span, "const initializer type mismatch: expected " + n)
    return val


def apply_hint_typed(val: ConstValue, is_f16: Bool, hint: Optional[TypeExpr], span: Span) raises WgslError -> CV:
    var out = apply_hint(val, hint, span)
    var n = _hint_name(hint)
    var out_f16: Bool
    if n == "f16":
        out_f16 = True
    elif n == "u32" or n == "i32" or n == "f32":
        out_f16 = False
    else:
        out_f16 = is_f16 and _is_f32(out)
    return CV(out, out_f16)


def _is_f32(v: ConstValue) -> Bool:
    match v:
        case ConstValue.F32(_):
            return True
        case _:
            return False


def _is_bool(v: ConstValue) -> Bool:
    match v:
        case ConstValue.Bool(_):
            return True
        case _:
            return False


def eval_scalar_cast(callee: String, v: ConstValue, span: Span) raises WgslError -> ConstValue:
    if callee == "u32":
        match v:
            case ConstValue.U32(x):
                return ConstValue.U32(x)
            case ConstValue.I32(x):
                return ConstValue.U32(_trunc_u32(Int(x)))
            case ConstValue.Bool(b):
                if b:
                    return ConstValue.U32(1)
                return ConstValue.U32(0)
            case ConstValue.F32(x):
                if isfinite(x):
                    return ConstValue.U32(_sat_u32(Float64(x)))
            case ConstValue.AbstractFloat(x):
                if isfinite(x):
                    return ConstValue.U32(_sat_u32(x))
            case ConstValue.AbstractInt(x):
                var u = try_u32(x)
                if not u:
                    raise WgslError.at(span, "const u32(" + String(x) + ") out of range")
                return ConstValue.U32(u.value())
        raise WgslError.at(span, "const u32() conversion from non-finite float")
    if callee == "i32":
        match v:
            case ConstValue.I32(x):
                return ConstValue.I32(x)
            case ConstValue.U32(x):
                return ConstValue.I32(_trunc_i32(Int(x)))
            case ConstValue.Bool(b):
                if b:
                    return ConstValue.I32(1)
                return ConstValue.I32(0)
            case ConstValue.F32(x):
                if isfinite(x):
                    return ConstValue.I32(_sat_i32(Float64(x)))
            case ConstValue.AbstractFloat(x):
                if isfinite(x):
                    return ConstValue.I32(_sat_i32(x))
            case ConstValue.AbstractInt(x):
                var i = try_i32_from_int(x)
                if not i:
                    raise WgslError.at(span, "const i32(" + String(x) + ") out of range")
                return ConstValue.I32(i.value())
        raise WgslError.at(span, "const i32() conversion from non-finite float")
    if callee == "f32" or callee == "f16":
        var x: Float64
        match v:
            case ConstValue.Bool(b):
                if b:
                    x = 1.0
                else:
                    x = 0.0
            case ConstValue.U32(n):
                x = Float64(n)
            case ConstValue.I32(n):
                x = Float64(n)
            case ConstValue.F32(n):
                x = Float64(n)
            case ConstValue.AbstractInt(n):
                x = Float64(n)
            case ConstValue.AbstractFloat(n):
                x = n
        return checked_const_float(x, callee, span)
    # bool(...)
    match v:
        case ConstValue.Bool(b):
            return ConstValue.Bool(b)
        case ConstValue.U32(x):
            return ConstValue.Bool(x != 0)
        case ConstValue.I32(x):
            return ConstValue.Bool(x != 0)
        case ConstValue.F32(x):
            return ConstValue.Bool(not isnan_f(Float64(x)) and x != 0.0)
        case ConstValue.AbstractInt(x):
            return ConstValue.Bool(x != 0)
        case ConstValue.AbstractFloat(x):
            return ConstValue.Bool(not isnan_f(x) and x != 0.0)


def isnan_f(x: Float64) -> Bool:
    return x != x


def eval_unary_const(op: UnOp, v: ConstValue, is_f16: Bool, span: Span) raises WgslError -> ConstValue:
    match v:
        case ConstValue.F32(x):
            if op == UnOp.Neg:
                if is_f16:
                    return checked_const_float(-Float64(x), "f16", span)
                return ConstValue.F32(-x)
        case ConstValue.AbstractFloat(x):
            if op == UnOp.Neg:
                return ConstValue.AbstractFloat(-x)
        case ConstValue.I32(x):
            if op == UnOp.Neg:
                if x == -2147483648:
                    raise WgslError.at(span, "i32 const negation overflow")
                return ConstValue.I32(-x)
            if op == UnOp.BitNot:
                return ConstValue.I32(x ^ -1)
        case ConstValue.AbstractInt(x):
            if op == UnOp.Neg:
                var r = _ck_sub(0, x)
                if not r:
                    raise WgslError.at(span, "integer const negation overflow")
                return ConstValue.AbstractInt(r.value())
            if op == UnOp.BitNot:
                return ConstValue.AbstractInt(-x - 1)
        case ConstValue.Bool(b):
            if op == UnOp.Not:
                return ConstValue.Bool(not b)
        case ConstValue.U32(x):
            if op == UnOp.BitNot:
                return ConstValue.U32(x ^ 0xFFFFFFFF)
    raise WgslError.at(span, "unsupported unary const op")


def _to_f64_operand(v: ConstValue, span: Span) raises WgslError -> Float64:
    match v:
        case ConstValue.F32(x):
            return Float64(x)
        case ConstValue.AbstractFloat(x):
            return x
        case ConstValue.AbstractInt(x):
            return Float64(x)
        case _:
            raise WgslError.at(span, "unsupported float const operand")


def _to_i64_operand(v: ConstValue, span: Span) raises WgslError -> Int:
    match v:
        case ConstValue.U32(x):
            return Int(x)
        case ConstValue.I32(x):
            return Int(x)
        case ConstValue.AbstractInt(x):
            return x
        case _:
            raise WgslError.at(span, "unsupported const operand")


def eval_bin_const(op: BinOp, l: ConstValue, r: ConstValue, is_f16: Bool, span: Span) raises WgslError -> ConstValue:
    if _is_bool(l) or _is_bool(r):
        if not (_is_bool(l) and _is_bool(r)):
            raise WgslError.at(span, "cannot mix bool with non-bool in const expression")
        var a = _bool_of(l)
        var b = _bool_of(r)
        if op == BinOp.LogAnd or op == BinOp.BitAnd:
            return ConstValue.Bool(a and b)
        if op == BinOp.LogOr or op == BinOp.BitOr:
            return ConstValue.Bool(a or b)
        if op == BinOp.Eq:
            return ConstValue.Bool(a == b)
        if op == BinOp.Ne:
            return ConstValue.Bool(a != b)
        raise WgslError.at(span, "unsupported bool const binary op")
    if _is_float_val(l) or _is_float_val(r):
        var a = _to_f64_operand(l, span)
        var b = _to_f64_operand(r, span)
        var out: Float64
        if op == BinOp.Add:
            out = a + b
        elif op == BinOp.Sub:
            out = a - b
        elif op == BinOp.Mul:
            out = a * b
        elif op == BinOp.Div:
            out = a / b
        elif op == BinOp.Mod:
            out = _fmod(a, b)
        elif op == BinOp.Eq:
            return ConstValue.Bool(a == b)
        elif op == BinOp.Ne:
            return ConstValue.Bool(a != b)
        elif op == BinOp.Lt:
            return ConstValue.Bool(a < b)
        elif op == BinOp.Le:
            return ConstValue.Bool(a <= b)
        elif op == BinOp.Gt:
            return ConstValue.Bool(a > b)
        elif op == BinOp.Ge:
            return ConstValue.Bool(a >= b)
        else:
            raise WgslError.at(span, "unsupported float const binary op")
        if _is_f32(l) or _is_f32(r):
            if not isfinite(out) or not isfinite(Float32(out)) or (is_f16 and abs(out) > F16_MAX):
                raise WgslError.at(span, "floating-point const arithmetic overflow or NaN")
            if is_f16:
                return ConstValue.F32(round_to_f16(out))
            return ConstValue.F32(Float32(out))
        if not isfinite(out):
            raise WgslError.at(span, "floating-point const arithmetic overflow or NaN")
        return ConstValue.AbstractFloat(out)
    var a = _to_i64_operand(l, span)
    var b = _to_i64_operand(r, span)
    var is_shift = op == BinOp.Shl or op == BinOp.Shr
    if not is_shift:
        if (_is_u32(l) and _is_i32(r)) or (_is_i32(l) and _is_u32(r)):
            raise WgslError.at(span, "cannot mix i32 and u32 in const expression")
    if is_shift and _is_i32(r):
        raise WgslError.at(span, "shift count in const expression must be u32 or non-negative abstract integer")
    if op == BinOp.Eq:
        return ConstValue.Bool(a == b)
    if op == BinOp.Ne:
        return ConstValue.Bool(a != b)
    if op == BinOp.Lt:
        return ConstValue.Bool(a < b)
    if op == BinOp.Le:
        return ConstValue.Bool(a <= b)
    if op == BinOp.Gt:
        return ConstValue.Bool(a > b)
    if op == BinOp.Ge:
        return ConstValue.Bool(a >= b)
    var is_u32 = _is_u32(l) or (not is_shift and _is_u32(r))
    var is_i32 = (not is_u32) and (_is_i32(l) or (not is_shift and _is_i32(r)))
    var max_shift = 64
    if is_u32 or is_i32:
        max_shift = 32
    var res: Optional[Int] = None
    if op == BinOp.Add:
        res = _ck_add(a, b)
    elif op == BinOp.Sub:
        res = _ck_sub(a, b)
    elif op == BinOp.Mul:
        res = _ck_mul(a, b)
    elif op == BinOp.Div:
        res = _ck_div(a, b)
    elif op == BinOp.Mod:
        if is_i32 and a == -2147483648 and b == -1:
            res = None
        else:
            res = _ck_rem(a, b)
    elif op == BinOp.Shl:
        if b >= 0 and b < max_shift:
            res = _ck_shl(a, b)
    elif op == BinOp.Shr:
        if b >= 0 and b < max_shift:
            res = a >> b
    elif op == BinOp.BitAnd:
        res = a & b
    elif op == BinOp.BitOr:
        res = a | b
    elif op == BinOp.BitXor:
        res = a ^ b
    else:
        raise WgslError.at(span, "unsupported integer const binary op")
    if not res:
        raise WgslError.at(span, "integer const arithmetic overflow or division by zero")
    var out = res.value()
    if is_u32:
        var u = try_u32(out)
        if not u:
            raise WgslError.at(span, "u32 const arithmetic overflow")
        return ConstValue.U32(u.value())
    if is_i32:
        var i = try_i32_from_int(out)
        if not i:
            raise WgslError.at(span, "i32 const arithmetic overflow")
        return ConstValue.I32(i.value())
    return ConstValue.AbstractInt(out)


def _bool_of(v: ConstValue) -> Bool:
    match v:
        case ConstValue.Bool(b):
            return b
        case _:
            return False


def _is_float_val(v: ConstValue) -> Bool:
    match v:
        case ConstValue.F32(_):
            return True
        case ConstValue.AbstractFloat(_):
            return True
        case _:
            return False


def _is_u32(v: ConstValue) -> Bool:
    match v:
        case ConstValue.U32(_):
            return True
        case _:
            return False


def _is_i32(v: ConstValue) -> Bool:
    match v:
        case ConstValue.I32(_):
            return True
        case _:
            return False


def _is_zero_int(v: ConstValue) -> Bool:
    match v:
        case ConstValue.U32(x):
            return x == 0
        case ConstValue.I32(x):
            return x == 0
        case ConstValue.AbstractInt(x):
            return x == 0
        case _:
            return False


def find_local(locals: List[LocalConst], name: String) -> Optional[LocalConst]:
    """Last binding with `name` wins (upstream find_local searches in reverse)."""
    var i = len(locals) - 1
    while i >= 0:
        if locals[i].name == name:
            return locals[i]
        i -= 1
    return None


def scalar_lookup(env: ScalarEnv, name: String) -> Optional[CV]:
    var lb = find_local(env.locals, name)
    if lb:
        var b = lb.value()
        if b.state == ConstState.Known and b.value:
            return CV(b.value.value(), b.is_f16)
        return None
    var v = env.consts.get(name)
    if v:
        return CV(v.value(), name in env.f16_names)
    return None


def eval_const_typed(env: ScalarEnv, expr: Expr, hint: Optional[TypeExpr], span: Span, depth: UInt32) raises WgslError -> CV:
    if depth > MAX_CHECK_DEPTH:
        raise WgslError.at(span, "expression exceeds maximum validation depth")
    var val: ConstValue
    var is_f16 = False
    match expr:
        case Expr.Lit(lit):
            match lit:
                case Literal.Bool(b):
                    val = ConstValue.Bool(b)
                case Literal.Int(v, suf):
                    if _suffix_is(suf, "u"):
                        val = ConstValue.U32(_trunc_u32(v))
                    elif _suffix_is(suf, "i"):
                        val = ConstValue.I32(_trunc_i32(v))
                    else:
                        val = ConstValue.AbstractInt(v)
                case Literal.Float(v, suf):
                    if _suffix_is(suf, "h"):
                        val = checked_const_float(v, "f16", span)
                        is_f16 = True
                    elif _suffix_is(suf, "f"):
                        val = ConstValue.F32(Float32(v))
                    else:
                        val = ConstValue.AbstractFloat(v)
        case Expr.Ident(name):
            var got = scalar_lookup(env, name)
            if not got:
                raise WgslError.at(span, "non-constant identifier '" + name + "' in const expression")
            val = got.value().v
            is_f16 = got.value().f16
        case Expr.Unary(op, inner):
            var inner_cv = eval_const_typed(env, inner[], None, span, depth + 1)
            var out = eval_unary_const(op, inner_cv.v, inner_cv.f16, span)
            val = out
            is_f16 = inner_cv.f16 and _is_f32(out)
        case Expr.Binary(op, left, right):
            var lc = eval_const_typed(env, left[], None, span, depth + 1)
            var rc = eval_const_typed(env, right[], None, span, depth + 1)
            var out = eval_bin_const(op, lc.v, rc.v, lc.f16 or rc.f16, span)
            val = out
            is_f16 = (lc.f16 or rc.f16) and _is_f32(out)
        case Expr.Call(callee, _, args):
            if is_scalar_ctor(callee) and len(args) == 0:
                val = scalar_zero(callee)
                is_f16 = callee == "f16"
            elif is_scalar_ctor(callee) and len(args) == 1:
                var a = eval_const_typed(env, args[0], None, span, depth + 1)
                val = eval_scalar_cast(callee, a.v, span)
                is_f16 = callee == "f16"
            else:
                raise WgslError.at(span, "non-scalar const call '" + callee + "'")
        case _:
            raise WgslError.at(span, "non-scalar const initializer")
    return apply_hint_typed(val, is_f16, hint, span)


def eval_const_in(
    consts: Dict[String, ConstValue], expr: Expr, hint: Optional[TypeExpr], span: Span, depth: UInt32
) raises WgslError -> ConstValue:
    var env = ScalarEnv(consts.copy(), List[LocalConst](), Set[String]())
    return eval_const_typed(env, expr, hint, span, depth).v


def env_check(env: ConstEnv, expr: Expr, hint: Optional[TypeExpr], depth: UInt32) raises WgslError -> Optional[CV]:
    """Upstream ConstEnv::check: None means the expression is a composite (non-scalar) const."""
    if depth > MAX_CHECK_DEPTH:
        raise WgslError.at(env.span, "expression exceeds maximum validation depth")
    match expr:
        case Expr.Lit(_):
            return eval_const_typed(env.scalars, expr, hint, env.span, depth)
        case Expr.Ident(name):
            var lb = find_local(env.scalars.locals, name)
            if lb:
                var b = lb.value()
                if b.state == ConstState.Known and b.value:
                    return apply_hint_typed(b.value.value(), b.is_f16, hint, env.span)
                if b.state == ConstState.Opaque:
                    return None
                raise WgslError.at(env.span, "non-constant identifier '" + name + "' in const expression")
            var v = env.scalars.consts.get(name)
            if v:
                var is_f16 = name in env.scalars.f16_names
                return apply_hint_typed(v.value(), is_f16, hint, env.span)
            if name in env.composite_consts:
                return None
            if env.has_overrides and name in env.overrides:
                raise WgslError.at(env.span, "override identifier '" + name + "' cannot be used in const expression")
            raise WgslError.at(env.span, "non-constant identifier '" + name + "' in const expression")
        case Expr.Unary(op, inner):
            if op == UnOp.AddrOf or op == UnOp.Deref:
                raise WgslError.at(env.span, "pointer operation is not allowed in const expression")
            var inner_cv = env_check(env, inner[], None, depth + 1)
            if not inner_cv:
                return None
            var cv = inner_cv.value()
            var out = eval_unary_const(op, cv.v, cv.f16, env.span)
            return apply_hint_typed(out, cv.f16 and _is_f32(out), hint, env.span)
        case Expr.Binary(op, left, right):
            var lv = env_check(env, left[], None, depth + 1)
            var rv = env_check(env, right[], None, depth + 1)
            if lv and rv:
                var l = lv.value()
                var r = rv.value()
                var out = eval_bin_const(op, l.v, r.v, l.f16 or r.f16, env.span)
                return apply_hint_typed(out, (l.f16 or r.f16) and _is_f32(out), hint, env.span)
            if (op == BinOp.Div or op == BinOp.Mod) and rv and _is_zero_int(rv.value().v):
                raise WgslError.at(env.span, "integer const division or remainder by zero")
            return None
        case Expr.Member(base, _):
            _ = env_check(env, base[], None, depth + 1)
            return None
        case Expr.Index(base, index):
            _ = env_check(env, base[], None, depth + 1)
            _ = env_check(env, index[], None, depth + 1)
            return None
        case Expr.Call(callee, targs, args):
            for arg in targs:
                match arg:
                    case TemplateArg.ExprArg(te):
                        _ = env_check(env, te, None, depth + 1)
                    case _:
                        pass
            var arg_vals = List[Optional[CV]]()
            for a in args:
                arg_vals.append(env_check(env, a, None, depth + 1))
            if is_scalar_ctor(callee):
                var n = len(args)
                if n == 0:
                    return apply_hint_typed(scalar_zero(callee), callee == "f16", hint, env.span)
                if n == 1:
                    var first = arg_vals[0]
                    if first:
                        var fv = first.value()
                        var cast = eval_scalar_cast(callee, fv.v, env.span)
                        return apply_hint_typed(cast, callee == "f16", hint, env.span)
                    return None
                raise WgslError.at(
                    env.span,
                    "scalar constructor '" + callee + "' expects 0 or 1 arguments, got " + String(n),
                )
            if is_const_callable(callee, env.structs, env.aliases):
                return None
            raise WgslError.at(env.span, "call to non-const function '" + callee + "' in const expression")


def env_eval_scalar(env: ConstEnv, expr: Expr, depth: UInt32) raises WgslError -> ConstValue:
    return eval_const_typed(env.scalars, expr, None, env.span, depth).v


def is_const_callable(callee: String, structs: Dict[String, StructLayout], aliases: Dict[String, Type]) -> Bool:
    if callee in structs or callee in aliases:
        return True
    if parse_mat_dims(callee):
        return True
    if parse_mat_alias(callee):
        return True
    return callee in _const_callable_builtins()


def _const_callable_builtins() -> List[String]:
    var out = List[String]()
    for n in _CONST_CALLABLE_NAMES.split():
        out.append(String(n))
    return out^


comptime _CONST_CALLABLE_NAMES = "array bitcast vec2 vec3 vec4 vec2f vec3f vec4f vec2u vec3u vec4u vec2i vec3i vec4i vec2h vec3h vec4h select any all dot distance length determinant transpose cross reflect refract faceForward abs acos acosh asin asinh atan atan2 atanh ceil clamp cos cosh degrees exp exp2 floor fma fract inverseSqrt ldexp log log2 max min mix normalize pow quantizeToF16 radians round saturate sign sin sinh smoothstep sqrt step tan tanh trunc countLeadingZeros countOneBits countTrailingZeros extractBits firstLeadingBit firstTrailingBit insertBits reverseBits pack2x16float pack2x16snorm pack2x16unorm pack4x8snorm pack4x8unorm unpack2x16float unpack2x16snorm unpack2x16unorm unpack4x8snorm unpack4x8unorm"


def _fmod(a: Float64, b: Float64) -> Float64:
    return a - b * trunc(a / b)


def materialize_abstract(v: ConstValue, span: Span) raises WgslError -> ConstValue:
    match v:
        case ConstValue.AbstractInt(x):
            var i = try_i32_from_int(x)
            if not i:
                raise WgslError.at(span, "override value " + String(x) + " out of i32 range")
            return ConstValue.I32(i.value())
        case ConstValue.AbstractFloat(x):
            return checked_const_float(x, "f32", span)
        case _:
            return v


def const_value_type(v: ConstValue, is_f16: Bool) -> Type:
    match v:
        case ConstValue.Bool(_):
            return Type.Scalar(Scalar.Bool)
        case ConstValue.U32(_):
            return Type.Scalar(Scalar.U32)
        case ConstValue.I32(_):
            return Type.Scalar(Scalar.I32)
        case ConstValue.AbstractInt(_):
            return Type.Scalar(Scalar.I32)
        case ConstValue.F32(_):
            if is_f16:
                return Type.Scalar(Scalar.F16)
            return Type.Scalar(Scalar.F32)
        case ConstValue.AbstractFloat(_):
            return Type.Scalar(Scalar.F32)


def scalar_type_hint(ty: Type) -> Optional[TypeExpr]:
    match ty:
        case Type.Scalar(s):
            if s == Scalar.U32:
                return TypeExpr.Named("u32")
            if s == Scalar.I32:
                return TypeExpr.Named("i32")
            if s == Scalar.F32:
                return TypeExpr.Named("f32")
            if s == Scalar.F16:
                return TypeExpr.Named("f16")
            return None
        case _:
            return None


def _insert_unique_case(mut seen: Set[Int], val: Int, span: Span) raises WgslError:
    if val in seen:
        raise WgslError.at(span, "duplicate switch case selector " + String(val))
    seen.add(val)


def record_switch_case_value(
    val: ConstValue,
    mut inferred: Optional[Scalar],
    mut seen_i32: Set[Int],
    mut seen_u32: Set[Int],
    mut seen_ai: List[Int],
    span: Span,
) raises WgslError:
    """Records one switch selector; rejects duplicates and type mixing (upstream record_switch_case_value)."""
    match val:
        case ConstValue.I32(v):
            if inferred and inferred.value() == Scalar.U32:
                raise WgslError.at(span, "switch case selector type mismatch: expected u32, got i32")
            if not inferred:
                inferred = Scalar.I32
                for prev in seen_ai:
                    var pv = try_i32_from_int(prev)
                    if not pv:
                        raise WgslError.at(span, "switch case selector " + String(prev) + " out of i32 range")
                    _insert_unique_case(seen_i32, Int(pv.value()), span)
                seen_ai = List[Int]()
            _insert_unique_case(seen_i32, Int(v), span)
        case ConstValue.U32(v):
            if inferred and inferred.value() == Scalar.I32:
                raise WgslError.at(span, "switch case selector type mismatch: expected i32, got u32")
            if not inferred:
                inferred = Scalar.U32
                for prev in seen_ai:
                    var pv = try_u32(prev)
                    if not pv:
                        raise WgslError.at(span, "switch case selector " + String(prev) + " out of u32 range")
                    _insert_unique_case(seen_u32, Int(pv.value()), span)
                seen_ai = List[Int]()
            _insert_unique_case(seen_u32, Int(v), span)
        case ConstValue.AbstractInt(v):
            if inferred and inferred.value() == Scalar.I32:
                var iv = try_i32_from_int(v)
                if not iv:
                    raise WgslError.at(span, "switch case selector " + String(v) + " out of i32 range")
                _insert_unique_case(seen_i32, Int(iv.value()), span)
            elif inferred and inferred.value() == Scalar.U32:
                var uv = try_u32(v)
                if not uv:
                    raise WgslError.at(span, "switch case selector " + String(v) + " out of u32 range")
                _insert_unique_case(seen_u32, Int(uv.value()), span)
            else:
                if v in seen_ai:
                    raise WgslError.at(span, "duplicate switch case selector " + String(v))
                seen_ai.append(v)
        case _:
            raise WgslError.at(span, "switch case selector must be an integer constant")
