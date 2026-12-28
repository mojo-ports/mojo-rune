# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/tex_builtins.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Return-type resolution and validation for WGSL texture, atomic, math, and derivative builtins.

Closure and thread-local replacements:
- upstream `is_ms: &dyn Fn(&Expr) -> bool` becomes `arg_ms: List[Bool]`, one flag per argument.
- upstream `consts` / `abs_vecs` closures become the `Dict` tables described in body.mojo.
- upstream's thread_local PROBE_ABS_VECS and `with_probe_abs_vecs(f)` become the explicit
  `compute_probe_abs_vecs` result, which body.mojo passes down as a value."""

from std.collections import Dict

from rune_wgsl.ast import AccessMode, AddressSpace, Expr, Module, TypeExpr
from rune_wgsl.check.ops import (
    eval_abstract_i64,
    operand_abstractness_with_vecs,
    vec_abstractness,
)
from rune_wgsl.check.shared_types_103_3 import (
    AbsVec,
    ConstValue,
    Scalar,
    Type,
    debug_type,
    is_abstract_int_expr_in,
    scalar_str,
    types_compatible_with_expr_in,
)
from rune_wgsl.lexer import Span, WgslError


@fieldwise_init
struct FloatOperand(Copyable, ImplicitlyCopyable, Movable):
    """Result of classify_float_operand: (width, concrete scalar); concrete is None when abstract."""

    var width: Optional[UInt8]
    var concrete: Optional[Scalar]


def compute_probe_abs_vecs(ast: Module, ctx_consts: Dict[String, ConstValue]) raises WgslError -> Dict[String, AbsVec]:
    """Abstract-vector flags of untyped module-level consts (upstream with_probe_abs_vecs, table part)."""
    var table = Dict[String, AbsVec]()
    for c in ast.consts:
        if not c.ty:
            var flags = vec_abstractness(ctx_consts.copy(), table.copy(), c.init)
            if flags[0] or flags[1]:
                table[c.name] = flags
    return table^


def is_ast_multisampled_tex(ast: Module, ty: TypeExpr) -> Bool:
    var cur = ty.copy()
    var steps = len(ast.aliases) + 1
    for _ in range(steps):
        match cur:
            case TypeExpr.Template(name, _):
                return name == "texture_multisampled_2d"
            case TypeExpr.Named(n):
                if n == "texture_depth_multisampled_2d":
                    return True
                var found = False
                for a in ast.aliases:
                    if a.name == n:
                        cur = a.ty.copy()
                        found = True
                        break
                if not found:
                    return False
    return False


def _sampled_scalar(ty: Type) -> Optional[Scalar]:
    match ty:
        case Type.Texture2d(s):
            return s
        case Type.Texture3d(s):
            return s
        case Type.Texture2dArray(s):
            return s
        case Type.TextureCube(s):
            return s
        case _:
            return None


def _storage_format_scalar(format: String) -> Scalar:
    if format.endswith("uint"):
        return Scalar.U32
    if format.endswith("sint"):
        return Scalar.I32
    return Scalar.F32


def _reject_ms_tex(callee: String, is_ms: Bool, span: Span) raises WgslError:
    if is_ms:
        raise WgslError.at(span, callee + "() does not support multisampled textures")


def _arg_is_ms(arg_ms: List[Bool], idx: Int) -> Bool:
    return idx < len(arg_ms) and arg_ms[idx]


def resolve_texture_builtin_return(
    callee: String, args: List[Expr], arg_tys: List[Type], arg_ms: List[Bool], span: Span
) raises WgslError -> Optional[Type]:
    """Return type of texture builtins (upstream resolve_texture_builtin_return)."""
    if callee == "textureSampleCompare" or callee == "textureSampleCompareLevel":
        _reject_ms_tex(callee, _arg_is_ms(arg_ms, 0), span)
        return Type.Scalar(Scalar.F32)
    if callee == "textureGatherCompare" or callee == "textureSampleBaseClampToEdge":
        _reject_ms_tex(callee, _arg_is_ms(arg_ms, 0), span)
        return Type.Vec(4, Scalar.F32)
    if callee == "textureSample" or callee == "textureSampleBias" or callee == "textureSampleLevel" or callee == "textureSampleGrad":
        _reject_ms_tex(callee, _arg_is_ms(arg_ms, 0), span)
        if len(arg_tys) == 0:
            return Type.Vec(4, Scalar.F32)
        var t0 = arg_tys[0]
        match t0:
            case Type.TextureDepth2d():
                return Type.Scalar(Scalar.F32)
            case _:
                var s = _sampled_scalar(t0)
                if s:
                    return Type.Vec(4, s.value())
                return Type.Vec(4, Scalar.F32)
    if callee == "textureLoad":
        if len(arg_tys) == 0:
            return Type.Vec(4, Scalar.F32)
        var t1 = arg_tys[0]
        match t1:
            case Type.TextureDepth2d():
                return Type.Scalar(Scalar.F32)
            case Type.TextureStorage2d(format, _):
                return Type.Vec(4, _storage_format_scalar(format))
            case _:
                var s2 = _sampled_scalar(t1)
                if s2:
                    return Type.Vec(4, s2.value())
                return Type.Vec(4, Scalar.F32)
    if callee == "textureGather":
        _reject_ms_tex(callee, _arg_is_ms(arg_ms, 0) or _arg_is_ms(arg_ms, 1), span)
        var scalar = Scalar.F32
        if len(arg_tys) > 1:
            match arg_tys[1]:
                case Type.Texture2d(s3):
                    scalar = s3
                case Type.Texture2dArray(s3):
                    scalar = s3
                case Type.TextureCube(s3):
                    scalar = s3
                case _:
                    pass
        return Type.Vec(4, scalar)
    if callee == "textureDimensions":
        if len(arg_tys) == 2 and _arg_is_ms(arg_ms, 0):
            raise WgslError.at(
                span, "textureDimensions() does not accept a level argument for multisampled textures"
            )
        return None
    if callee == "textureNumSamples":
        if len(args) != 1 or len(arg_tys) != 1:
            raise WgslError.at(
                span, "textureNumSamples() expects 1 argument, got " + String(len(arg_tys))
            )
        if not _arg_is_ms(arg_ms, 0):
            raise WgslError.at(
                span, "textureNumSamples() requires a multisampled texture, got " + debug_type(arg_tys[0])
            )
        return Type.Scalar(Scalar.U32)
    return None


def is_derivative_builtin(callee: String) -> Bool:
    return (
        callee == "dpdx"
        or callee == "dpdy"
        or callee == "fwidth"
        or callee == "dpdxFine"
        or callee == "dpdyFine"
        or callee == "fwidthFine"
        or callee == "dpdxCoarse"
        or callee == "dpdyCoarse"
        or callee == "fwidthCoarse"
    )


def classify_float_operand(
    ty: Type,
    expr: Expr,
    consts: Dict[String, ConstValue],
    abs_vecs: Dict[String, AbsVec],
    allow_f16: Bool,
) raises WgslError -> Optional[FloatOperand]:
    """Classifies a floating-point scalar or vector operand (upstream classify_float_operand)."""
    var width: Optional[UInt8] = None
    var s: Scalar
    match ty:
        case Type.Scalar(x):
            s = x
        case Type.Vec(n, x):
            width = n
            s = x
        case _:
            return None
    var oa = operand_abstractness_with_vecs(ty, expr, consts, abs_vecs)
    if oa[1]:
        return FloatOperand(width, None)
    if s == Scalar.F32:
        return FloatOperand(width, Scalar.F32)
    if s == Scalar.F16 and allow_f16:
        return FloatOperand(width, Scalar.F16)
    return None


def _check_atomic_int_arg(
    callee: String,
    label: String,
    scalar: Scalar,
    expr: Expr,
    got: Type,
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError:
    var expected = Type.Scalar(scalar)
    if not types_compatible_with_expr_in(expected, got, expr, consts):
        raise WgslError.at(
            span,
            callee + "() " + label + " argument type mismatch: expected " + debug_type(expected) + ", got " + debug_type(got),
        )
    if is_abstract_int_expr_in(consts, expr):
        var v = eval_abstract_i64(expr, consts)
        var bad = True
        if v:
            var x = v.value()
            if scalar == Scalar.I32:
                bad = not (x >= -2147483648 and x <= 2147483647)
            elif scalar == Scalar.U32:
                bad = not (x >= 0 and x <= 4294967295)
        if bad:
            raise WgslError.at(
                span, callee + "() " + label + " argument out of " + scalar_str(scalar) + " range"
            )


def _bad_ptr_error(callee: String, qual: String, got: Type, span: Span) -> WgslError:
    return WgslError.at(
        span,
        callee + "() requires a " + qual + " pointer to atomic<i32> or atomic<u32>, got " + debug_type(got),
    )


def resolve_atomic_builtin_return(
    callee: String, args: List[Expr], arg_tys: List[Type], consts: Dict[String, ConstValue], span: Span
) raises WgslError -> Optional[Type]:
    var expected_args: Int
    var allow_read = False
    if callee == "atomicLoad":
        expected_args = 1
        allow_read = True
    elif (
        callee == "atomicStore"
        or callee == "atomicAdd"
        or callee == "atomicSub"
        or callee == "atomicMax"
        or callee == "atomicMin"
        or callee == "atomicAnd"
        or callee == "atomicOr"
        or callee == "atomicXor"
        or callee == "atomicExchange"
    ):
        expected_args = 2
    elif callee == "atomicCompareExchangeWeak":
        expected_args = 3
    else:
        return None
    if len(args) != expected_args or len(arg_tys) != expected_args:
        var noun = "arguments"
        if expected_args == 1:
            noun = "argument"
        raise WgslError.at(
            span, callee + "() expects " + String(expected_args) + " " + noun + ", got " + String(len(arg_tys))
        )
    var qual = "writable"
    if allow_read:
        qual = "readable"
    var scalar: Scalar
    match arg_tys[0]:
        case Type.Ptr(space, inner, access):
            if not (space == AddressSpace.Workgroup or space == AddressSpace.Storage):
                raise _bad_ptr_error(callee, qual, arg_tys[0], span)
            var access_ok = access == AccessMode.ReadWrite or (access == AccessMode.Read and allow_read)
            if not access_ok:
                raise _bad_ptr_error(callee, qual, arg_tys[0], span)
            match inner[]:
                case Type.Atomic(s):
                    if not (s == Scalar.I32 or s == Scalar.U32):
                        raise _bad_ptr_error(callee, qual, arg_tys[0], span)
                    scalar = s
                case _:
                    raise _bad_ptr_error(callee, qual, arg_tys[0], span)
        case _:
            raise _bad_ptr_error(callee, qual, arg_tys[0], span)
    if callee == "atomicLoad":
        return Type.Scalar(scalar)
    if callee == "atomicStore":
        _check_atomic_int_arg(callee, "value", scalar, args[1], arg_tys[1], consts, span)
        return Type.Void()
    if callee == "atomicCompareExchangeWeak":
        _check_atomic_int_arg(callee, "compare", scalar, args[1], arg_tys[1], consts, span)
        _check_atomic_int_arg(callee, "value", scalar, args[2], arg_tys[2], consts, span)
        if scalar == Scalar.I32:
            return Type.Struct("__atomic_compare_exchange_result<i32>")
        return Type.Struct("__atomic_compare_exchange_result<u32>")
    _check_atomic_int_arg(callee, "value", scalar, args[1], arg_tys[1], consts, span)
    return Type.Scalar(scalar)


def resolve_math_or_derivative_builtin(
    callee: String,
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    abs_vecs: Dict[String, AbsVec],
    span: Span,
) raises WgslError -> Optional[Type]:
    """Return type of float math, cross, quantize and derivative builtins (upstream resolve_math_or_derivative_builtin)."""
    var atomic = resolve_atomic_builtin_return(callee, args, arg_tys, consts, span)
    if atomic:
        return atomic.value()
    if callee == "atan" or callee == "sinh" or callee == "saturate":
        if len(args) != 1 or len(arg_tys) != 1:
            raise WgslError.at(span, callee + "() expects 1 argument, got " + String(len(arg_tys)))
        var fo = classify_float_operand(arg_tys[0], args[0], consts, abs_vecs, True)
        if not fo:
            raise WgslError.at(
                span,
                callee + "() requires a floating-point scalar or vector, got " + debug_type(arg_tys[0]),
            )
        var f = fo.value()
        var s = Scalar.F32
        if f.concrete:
            s = f.concrete.value()
        if f.width:
            return Type.Vec(f.width.value(), s)
        return Type.Scalar(s)
    if callee == "cross":
        if len(args) != 2 or len(arg_tys) != 2:
            raise WgslError.at(span, "cross() expects 2 arguments, got " + String(len(arg_tys)))
        var c0 = classify_float_operand(arg_tys[0], args[0], consts, abs_vecs, True)
        var c1 = classify_float_operand(arg_tys[1], args[1], consts, abs_vecs, True)
        var ok = False
        if c0 and c1:
            var w0 = c0.value().width
            var w1 = c1.value().width
            ok = w0 and w1 and w0.value() == 3 and w1.value() == 3
        if not ok:
            raise WgslError.at(
                span,
                "cross() requires matching vec3<f32> or vec3<f16> operands, got "
                + debug_type(arg_tys[0]) + " and " + debug_type(arg_tys[1]),
            )
        var k0 = c0.value().concrete
        var k1 = c1.value().concrete
        var s2 = Scalar.F32
        if k0 and k1:
            if k0.value() != k1.value():
                raise WgslError.at(
                    span,
                    "cross() requires matching float element types, got "
                    + debug_type(arg_tys[0]) + " and " + debug_type(arg_tys[1]),
                )
            s2 = k0.value()
        elif k0:
            s2 = k0.value()
        elif k1:
            s2 = k1.value()
        return Type.Vec(3, s2)
    if callee == "quantizeToF16" or is_derivative_builtin(callee):
        if len(args) != 1 or len(arg_tys) != 1:
            raise WgslError.at(span, callee + "() expects 1 argument, got " + String(len(arg_tys)))
        var fo2 = classify_float_operand(arg_tys[0], args[0], consts, abs_vecs, False)
        if not fo2:
            raise WgslError.at(
                span, callee + "() requires an f32 scalar or vector, got " + debug_type(arg_tys[0])
            )
        var w2 = fo2.value().width
        if w2:
            return Type.Vec(w2.value(), Scalar.F32)
        return Type.Scalar(Scalar.F32)
    return None
