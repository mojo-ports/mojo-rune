# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/ops.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Operator typing, constructor/builtin validation, layout helpers, and return-flow analysis.

Closure replacements: upstream takes `consts: &dyn Fn(&str) -> Option<ConstValue>` and
`abs_vecs: &dyn Fn(&str) -> (bool, bool)`. Here `consts` is the Dict of scalar constants visible
at the call site and `abs_vecs` the Dict of abstract-vector flags (name -> (abs_int, abs_float)).
Upstream's `&CheckCtx` is replaced by the `aliases` and `structs` tables plus `first_ty` and
`array_ty`, the template-argument types the caller already resolved (see body.mojo)."""

from std.collections import Dict
from std.memory import ArcPointer

from rune_wgsl.ast import AddressSpace, BinOp, Expr, Literal, Stmt, TemplateArg, UnOp
from rune_wgsl.check.matrix import (
    check_matrix_binary,
    contains_runtime_sized_array,
    validate_mat_ctor_args,
)
from rune_wgsl.check.shared_types_103_3 import (
    AbsVec,
    ConstValue,
    Scalar,
    StructLayout,
    Type,
    is_abstract_float_expr_in,
    is_abstract_int_expr_in,
    is_abstract_int_vec_expr_in,
    parse_mat_alias,
    parse_mat_dims,
    scalar_str,
    try_u32,
    type_is_void,
    types_compatible_with_expr_in,
    types_eq_ignoring_zero_stride,
    debug_type,
    binop_str,
)
from rune_wgsl.lexer import Span, WgslError


def scalar_of_ty(ty: Type) -> Scalar:
    match ty:
        case Type.Scalar(s):
            return s
        case Type.Vec(_, s):
            return s
        case Type.Mat(_, _, s):
            return s
        case Type.Atomic(s):
            return s
        case _:
            return Scalar.F32


def stmt_span(stmt: Stmt) -> Span:
    match stmt:
        case Stmt.Let(_, _, _, span):
            return span
        case Stmt.Const(_, _, _, span):
            return span
        case Stmt.Var(_, _, _, span):
            return span
        case Stmt.Assign(_, _, _, span):
            return span
        case Stmt.PhonyAssign(_, span):
            return span
        case Stmt.IncrDecr(_, _, span):
            return span
        case Stmt.Return(_, span):
            return span
        case Stmt.If(_, _, _, span):
            return span
        case Stmt.For(_, _, _, _, span):
            return span
        case Stmt.While(_, _, span):
            return span
        case Stmt.Loop(_, _, span):
            return span
        case Stmt.Switch(_, _, span):
            return span
        case Stmt.Break(span):
            return span
        case Stmt.Continue(span):
            return span
        case Stmt.Discard(span):
            return span
        case _:
            return Span()


def _nonzero_abs(_name: String) -> AbsVec:
    return (False, False)


def operand_abstractness_with_vecs(
    ty: Type, expr: Expr, consts: Dict[String, ConstValue], abs_vecs: Dict[String, AbsVec]
) raises WgslError -> AbsVec:
    match ty:
        case Type.Scalar(_):
            var ai = is_abstract_int_expr_in(consts, expr)
            return (ai, ai or is_abstract_float_expr_in(consts, expr))
        case Type.Vec(_, _):
            return vec_abstractness(consts, abs_vecs, expr)
        case _:
            return (False, False)


def operand_abstractness(ty: Type, expr: Expr, consts: Dict[String, ConstValue]) raises WgslError -> AbsVec:
    var none: Dict[String, AbsVec] = Dict[String, AbsVec]()
    return operand_abstractness_with_vecs(ty, expr, consts, none)


def vec_abstractness(
    consts: Dict[String, ConstValue], abs_vecs: Dict[String, AbsVec], expr: Expr
) raises WgslError -> AbsVec:
    match expr:
        case Expr.Ident(name):
            var f = abs_vecs.get(name)
            if f:
                return f.value()
            return (False, False)
        case Expr.Call(callee, targs, args):
            if (callee == "vec2" or callee == "vec3" or callee == "vec4") and len(targs) == 0 and len(args) > 0:
                var ai = True
                var af = True
                for a in args:
                    var sai = is_abstract_int_expr_in(consts, a)
                    var sub = vec_abstractness(consts, abs_vecs, a)
                    var saf = is_abstract_float_expr_in(consts, a)
                    ai = ai and (sai or sub[0])
                    af = af and (sai or saf or sub[1])
                return (ai, af)
            return (False, False)
        case _:
            return (False, False)


def resolve_scalar_pair(
    ls: Scalar, l_ai: Bool, l_af: Bool, rs: Scalar, r_ai: Bool, r_af: Bool, allow_bool: Bool
) -> Optional[Scalar]:
    if ls == Scalar.Bool or rs == Scalar.Bool:
        if allow_bool and ls == rs:
            return Scalar.Bool
        return None
    if ls == rs:
        return ls
    if l_ai:
        return rs
    if r_ai:
        return ls
    if l_af and (rs == Scalar.F32 or rs == Scalar.F16):
        return rs
    if r_af and (ls == Scalar.F32 or ls == Scalar.F16):
        return ls
    return None


def _ck_add(a: Int, b: Int) -> Optional[Int]:
    if b > 0 and a > 9223372036854775807 - b:
        return None
    if b < 0 and a < -9223372036854775808 - b:
        return None
    return a + b


def _ck_sub(a: Int, b: Int) -> Optional[Int]:
    if b < 0 and a > 9223372036854775807 + b:
        return None
    if b > 0 and a < -9223372036854775808 + b:
        return None
    return a - b


def _ck_mul(a: Int, b: Int) -> Optional[Int]:
    if a == 0 or b == 0:
        return 0
    if a == -1:
        if b == -9223372036854775808:
            return None
        return -b
    if b == -1:
        if a == -9223372036854775808:
            return None
        return -a
    var r = a * b
    if r // a != b:
        return None
    return r


def eval_abstract_i64(expr: Expr, consts: Dict[String, ConstValue]) -> Optional[Int]:
    match expr:
        case Expr.Lit(lit):
            match lit:
                case Literal.Int(v, suf):
                    if not suf:
                        return v
                    return None
                case _:
                    return None
        case Expr.Ident(name):
            var c = consts.get(name)
            if not c:
                return None
            match c.value():
                case ConstValue.AbstractInt(v):
                    return v
                case _:
                    return None
        case Expr.Unary(op, inner):
            if op == UnOp.Neg:
                var v = eval_abstract_i64(inner[], consts)
                if not v:
                    return None
                return _ck_sub(0, v.value())
            if op == UnOp.BitNot:
                var w = eval_abstract_i64(inner[], consts)
                if not w:
                    return None
                return -w.value() - 1
            return None
        case Expr.Binary(op, left, right):
            var la = eval_abstract_i64(left[], consts)
            if not la:
                return None
            var rb = eval_abstract_i64(right[], consts)
            if not rb:
                return None
            var a = la.value()
            var b = rb.value()
            if op == BinOp.Add:
                return _ck_add(a, b)
            if op == BinOp.Sub:
                return _ck_sub(a, b)
            if op == BinOp.Mul:
                return _ck_mul(a, b)
            if op == BinOp.Div:
                if b == 0 or (a == -9223372036854775808 and b == -1):
                    return None
                var q = a // b
                var rem = a - q * b
                if rem != 0 and ((a < 0) != (b < 0)):
                    q += 1
                return q
            if op == BinOp.Mod:
                if b == 0 or (a == -9223372036854775808 and b == -1):
                    return None
                var q2 = a // b
                if (a - q2 * b) != 0 and ((a < 0) != (b < 0)):
                    q2 += 1
                return a - q2 * b
            if op == BinOp.BitAnd:
                return a & b
            if op == BinOp.BitOr:
                return a | b
            if op == BinOp.BitXor:
                return a ^ b
            if op == BinOp.Shl:
                if b >= 0 and b < 64:
                    return a << b
                return None
            if op == BinOp.Shr:
                if b >= 0 and b < 64:
                    return a >> b
                return None
            return None
        case _:
            return None


def has_negative_abstract_int(expr: Expr, consts: Dict[String, ConstValue]) -> Bool:
    var v = eval_abstract_i64(expr, consts)
    if v:
        return v.value() < 0
    match expr:
        case Expr.Call(callee, targs, args):
            if (callee == "vec2" or callee == "vec3" or callee == "vec4") and len(targs) == 0:
                for a in args:
                    if has_negative_abstract_int(a, consts):
                        return True
            return False
        case _:
            return False


def types_return_compatible(expected: Type, got: Type) -> Bool:
    if expected == got:
        return True
    match expected:
        case Type.Scalar(es):
            match got:
                case Type.Scalar(gs):
                    if (es == Scalar.F32 or es == Scalar.F16) and (gs == Scalar.F32 or gs == Scalar.F16 or gs == Scalar.I32):
                        return True
                    if es == Scalar.U32 and gs == Scalar.I32:
                        return True
                    return False
                case _:
                    return False
        case Type.Vec(en, es):
            match got:
                case Type.Vec(gn, gs):
                    return (
                        en == gn
                        and (es == Scalar.F32 or es == Scalar.F16)
                        and (gs == Scalar.F32 or gs == Scalar.F16)
                    )
                case _:
                    return False
        case Type.Array(_, _, _):
            match got:
                case Type.Array(_, _, _):
                    return types_eq_ignoring_zero_stride(expected, got)
                case _:
                    return False
        case _:
            return False


def check_unary_type(
    op: UnOp, inner: Type, expr: Expr, consts: Dict[String, ConstValue], span: Span
) raises WgslError -> Type:
    if op == UnOp.Neg:
        match inner:
            case Type.Scalar(s):
                if s == Scalar.I32 or s == Scalar.F32 or s == Scalar.F16:
                    return inner
            case Type.Vec(_, s):
                if s == Scalar.I32 or s == Scalar.F32 or s == Scalar.F16:
                    return inner
            case Type.Mat(_, _, s):
                if s == Scalar.F32 or s == Scalar.F16:
                    return inner
            case _:
                pass
        if is_abstract_int_expr_in(consts, expr):
            return inner
        raise WgslError.at(
            span,
            "unary '-' requires signed numeric scalar, vector, or float matrix, got " + debug_type(inner),
        )
    if op == UnOp.Not:
        match inner:
            case Type.Scalar(s):
                if s == Scalar.Bool:
                    return inner
            case Type.Vec(_, s):
                if s == Scalar.Bool:
                    return inner
            case _:
                pass
        raise WgslError.at(span, "unary '!' requires bool scalar or vector, got " + debug_type(inner))
    if op == UnOp.BitNot:
        match inner:
            case Type.Scalar(s):
                if s == Scalar.I32 or s == Scalar.U32:
                    return inner
            case Type.Vec(_, s):
                if s == Scalar.I32 or s == Scalar.U32:
                    return inner
            case _:
                pass
        raise WgslError.at(span, "unary '~' requires integer scalar or vector, got " + debug_type(inner))
    raise WgslError.at(span, "AddrOf/Deref handled in BodyChecker")


def _mismatch(span: Span, op: BinOp, lt: Type, rt: Type) -> WgslError:
    return WgslError.at(
        span,
        "incompatible operand types for " + binop_str(op) + ": " + debug_type(lt) + " and " + debug_type(rt),
    )


def check_binary_type(
    op: BinOp,
    lt: Type,
    rt: Type,
    left: Expr,
    right: Expr,
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError -> Type:
    var mres = check_matrix_binary(op, lt, rt, left, right, consts, span)
    if mres:
        return mres.value()
    var lo = operand_abstractness(lt, left, consts)
    var ro = operand_abstractness(rt, right, consts)
    var l_ai = lo[0]
    var l_af = lo[1]
    var r_ai = ro[0]
    var r_af = ro[1]
    if op == BinOp.LogAnd or op == BinOp.LogOr:
        if lt == Type.Scalar(Scalar.Bool) and rt == Type.Scalar(Scalar.Bool):
            return Type.Scalar(Scalar.Bool)
        raise _mismatch(span, op, lt, rt)
    if op == BinOp.Eq or op == BinOp.Ne or op == BinOp.Lt or op == BinOp.Le or op == BinOp.Gt or op == BinOp.Ge:
        var allow_bool = op == BinOp.Eq or op == BinOp.Ne
        match lt:
            case Type.Scalar(ls):
                match rt:
                    case Type.Scalar(rs):
                        var r = resolve_scalar_pair(ls, l_ai, l_af, rs, r_ai, r_af, allow_bool)
                        if r:
                            return Type.Scalar(Scalar.Bool)
                        raise _mismatch(span, op, lt, rt)
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case Type.Vec(n, ls):
                match rt:
                    case Type.Vec(m, rs):
                        if n != m:
                            raise _mismatch(span, op, lt, rt)
                        var r2 = resolve_scalar_pair(ls, l_ai, l_af, rs, r_ai, r_af, allow_bool)
                        if r2:
                            return Type.Vec(n, Scalar.Bool)
                        raise _mismatch(span, op, lt, rt)
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case _:
                raise _mismatch(span, op, lt, rt)
    if op == BinOp.Shl or op == BinOp.Shr:
        var ls2: Scalar
        var rs2: Scalar
        match lt:
            case Type.Scalar(a):
                match rt:
                    case Type.Scalar(b):
                        ls2 = a
                        rs2 = b
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case Type.Vec(n, a):
                match rt:
                    case Type.Vec(m, b):
                        if n != m:
                            raise _mismatch(span, op, lt, rt)
                        ls2 = a
                        rs2 = b
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case _:
                raise _mismatch(span, op, lt, rt)
        if not (ls2 == Scalar.I32 or ls2 == Scalar.U32):
            raise _mismatch(span, op, lt, rt)
        if rs2 == Scalar.U32:
            return lt
        if r_ai:
            if has_negative_abstract_int(right, consts):
                raise WgslError.at(span, "shift count cannot be negative")
            return lt
        raise WgslError.at(
            span, "shift count must be u32 or non-negative abstract integer, got " + debug_type(rt)
        )
    if op == BinOp.BitAnd or op == BinOp.BitOr or op == BinOp.BitXor:
        var allow_bool2 = op == BinOp.BitAnd or op == BinOp.BitOr
        var width: Optional[UInt8] = None
        var ls3: Scalar
        var rs3: Scalar
        match lt:
            case Type.Scalar(a):
                match rt:
                    case Type.Scalar(b):
                        ls3 = a
                        rs3 = b
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case Type.Vec(n, a):
                match rt:
                    case Type.Vec(m, b):
                        if n != m:
                            raise _mismatch(span, op, lt, rt)
                        width = n
                        ls3 = a
                        rs3 = b
                    case _:
                        raise _mismatch(span, op, lt, rt)
            case _:
                raise _mismatch(span, op, lt, rt)
        var s_opt = resolve_scalar_pair(ls3, l_ai, l_af, rs3, r_ai, r_af, allow_bool2)
        if not s_opt:
            raise _mismatch(span, op, lt, rt)
        var s = s_opt.value()
        if not (s == Scalar.I32 or s == Scalar.U32) and not (allow_bool2 and s == Scalar.Bool):
            raise _mismatch(span, op, lt, rt)
        if width:
            return Type.Vec(width.value(), s)
        return Type.Scalar(s)
    # Add, Sub, Mul, Div, Mod
    var width2: Optional[UInt8] = None
    var ls4: Scalar
    var rs4: Scalar
    match lt:
        case Type.Scalar(a):
            match rt:
                case Type.Scalar(b):
                    ls4 = a
                    rs4 = b
                case Type.Vec(n, b):
                    width2 = n
                    ls4 = a
                    rs4 = b
                case _:
                    raise _mismatch(span, op, lt, rt)
        case Type.Vec(n, a):
            match rt:
                case Type.Vec(m, b):
                    if n != m:
                        raise _mismatch(span, op, lt, rt)
                    width2 = n
                    ls4 = a
                    rs4 = b
                case Type.Scalar(b):
                    width2 = n
                    ls4 = a
                    rs4 = b
                case _:
                    raise _mismatch(span, op, lt, rt)
        case _:
            raise _mismatch(span, op, lt, rt)
    var s4 = resolve_scalar_pair(ls4, l_ai, l_af, rs4, r_ai, r_af, False)
    if not s4:
        raise _mismatch(span, op, lt, rt)
    if width2:
        return Type.Vec(width2.value(), s4.value())
    return Type.Scalar(s4.value())


def validate_struct_ctor_args(
    name: String,
    sl: StructLayout,
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError:
    if len(args) == 0:
        return
    if len(args) != len(sl.fields):
        raise WgslError.at(
            span,
            "struct '" + name + "' expects " + String(len(sl.fields)) + " fields, got " + String(len(args)),
        )
    for i in range(len(args)):
        var field = sl.fields[i].copy()
        if not types_compatible_with_expr_in(field.ty, arg_tys[i], args[i], consts):
            raise WgslError.at(
                span,
                "struct '" + name + "' field '" + field.name + "' type mismatch: expected "
                + debug_type(field.ty) + ", got " + debug_type(arg_tys[i]),
            )


def validate_vec_ctor_args(
    n: UInt8,
    hint: Scalar,
    has_explicit_type: Bool,
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError -> Scalar:
    var nstr = String(n)
    if len(args) == 0:
        return hint
    if len(args) == 1:
        match arg_tys[0]:
            case Type.Scalar(as_):
                if has_explicit_type and not types_compatible_with_expr_in(
                    Type.Scalar(hint), Type.Scalar(as_), args[0], consts
                ):
                    raise WgslError.at(
                        span, "vec" + nstr + "<" + scalar_str(hint) + "> splat argument mismatch: got " + scalar_str(as_)
                    )
                if has_explicit_type:
                    return hint
                return as_
            case Type.Vec(m, vs):
                if m == n:
                    if has_explicit_type:
                        return hint
                    return vs
                raise WgslError.at(span, "vec" + nstr + " constructor cannot convert from vec" + String(m))
            case _:
                raise WgslError.at(
                    span, "vec" + nstr + " constructor expects scalar or vector argument, got " + debug_type(arg_tys[0])
                )
    var total = 0
    for got in arg_tys:
        match got:
            case Type.Scalar(_):
                total += 1
            case Type.Vec(k, _):
                total += Int(k)
            case _:
                raise WgslError.at(
                    span, "vec" + nstr + " constructor expects scalar or vector arguments, got " + debug_type(got)
                )
    if total != Int(n):
        raise WgslError.at(span, "vec" + nstr + " constructor expects " + nstr + " components, got " + String(total))
    if has_explicit_type:
        for idx in range(len(args)):
            var got = arg_tys[idx]
            var expected: Type
            match got:
                case Type.Scalar(_):
                    expected = Type.Scalar(hint)
                case Type.Vec(k, _):
                    expected = Type.Vec(k, hint)
                case _:
                    expected = Type.Void()
            if not types_compatible_with_expr_in(expected, got, args[idx], consts):
                raise WgslError.at(
                    span,
                    "vec" + nstr + "<" + scalar_str(hint) + "> argument " + String(idx + 1) + " mismatch: expected "
                    + debug_type(expected) + ", got " + debug_type(got),
                )
        return hint
    var has_cur = False
    var cs = Scalar.F32
    var cai = False
    var caf = False
    for idx in range(len(args)):
        var got = arg_tys[idx]
        var s: Scalar
        match got:
            case Type.Scalar(x):
                s = x
            case Type.Vec(_, x):
                s = x
            case _:
                s = Scalar.F32
        var oa = operand_abstractness(got, args[idx], consts)
        if not has_cur:
            cs = s
            cai = oa[0]
            caf = oa[1]
            has_cur = True
        else:
            var nxt = resolve_scalar_pair(cs, cai, caf, s, oa[0], oa[1], True)
            if not nxt:
                raise WgslError.at(
                    span,
                    "vec" + nstr + " argument " + String(idx + 1) + " scalar mismatch: " + scalar_str(cs)
                    + " and " + scalar_str(s),
                )
            var ncai = cai and oa[0]
            var ncaf = caf and oa[1]
            cs = nxt.value()
            cai = ncai
            caf = ncaf
    if has_cur:
        return cs
    return hint


def validate_array_ctor_args(
    elem: Type,
    tpl_len: Optional[UInt32],
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError -> UInt32:
    if len(args) == 0:
        if not tpl_len:
            raise WgslError.at(span, "zero-value array constructor requires an explicit length")
        return tpl_len.value()
    if tpl_len and len(args) != Int(tpl_len.value()):
        raise WgslError.at(
            span,
            "array constructor expects " + String(tpl_len.value()) + " elements, got " + String(len(args)),
        )
    for idx in range(len(args)):
        if not types_compatible_with_expr_in(elem, arg_tys[idx], args[idx], consts):
            raise WgslError.at(
                span,
                "array constructor element " + String(idx + 1) + " type mismatch: expected "
                + debug_type(elem) + ", got " + debug_type(arg_tys[idx]),
            )
    return UInt32(len(args))


def infer_array_ctor_elem(
    args: List[Expr], arg_tys: List[Type], consts: Dict[String, ConstValue], span: Span
) raises WgslError -> Type:
    if len(args) == 0:
        raise WgslError.at(span, "array() requires at least one element")
    var elem = arg_tys[0]
    var elem_expr = args[0].copy()
    for idx in range(1, len(args)):
        var got = arg_tys[idx]
        if types_compatible_with_expr_in(elem, got, args[idx], consts):
            continue
        if types_compatible_with_expr_in(got, elem, elem_expr, consts):
            elem = got
            elem_expr = args[idx].copy()
            continue
        raise WgslError.at(
            span, "array() element type mismatch: expected " + debug_type(elem) + ", got " + debug_type(got)
        )
    for idx in range(len(args)):
        if not types_compatible_with_expr_in(elem, arg_tys[idx], args[idx], consts):
            raise WgslError.at(
                span,
                "array() element " + String(idx + 1) + " type mismatch: expected " + debug_type(elem)
                + ", got " + debug_type(arg_tys[idx]),
            )
    return elem


def validate_array_length_call(arg_tys: List[Type], span: Span) raises WgslError:
    if len(arg_tys) != 1:
        raise WgslError.at(span, "arrayLength() expects 1 argument, got " + String(len(arg_tys)))
    match arg_tys[0]:
        case Type.Ptr(sp, inner, _):
            if sp == AddressSpace.Storage:
                match inner[]:
                    case Type.Array(_, n, _):
                        if not n:
                            return
                    case _:
                        pass
        case _:
            pass
    raise WgslError.at(
        span,
        "arrayLength() requires a pointer to a storage runtime-sized array, got " + debug_type(arg_tys[0]),
    )


def _first_or_f32(arg_tys: List[Type]) -> Type:
    if len(arg_tys) == 0:
        return Type.Scalar(Scalar.F32)
    return arg_tys[0]


def _vec_or_first(arg_tys: List[Type]) -> Type:
    for t in arg_tys:
        match t:
            case Type.Vec(_, _):
                return t
            case _:
                pass
    return _first_or_f32(arg_tys)


def resolve_std_builtin_return(
    callee: String,
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError -> Optional[Type]:
    var n = len(arg_tys)
    if callee == "select" and n == 3:
        return _first_or_f32(arg_tys)
    if (callee == "any" or callee == "all") and n == 1:
        return Type.Scalar(Scalar.Bool)
    if callee == "dot" and len(args) == 2 and n == 2:
        var a0 = arg_tys[0]
        var a1 = arg_tys[1]
        match a0:
            case Type.Vec(n0, s0):
                match a1:
                    case Type.Vec(n1, s1):
                        if n0 == n1:
                            var lo = operand_abstractness(a0, args[0], consts)
                            var ro = operand_abstractness(a1, args[1], consts)
                            var s_opt = resolve_scalar_pair(s0, lo[0], lo[1], s1, ro[0], ro[1], False)
                            if not s_opt:
                                raise WgslError.at(
                                    span,
                                    "dot() requires matching numeric vector types, got "
                                    + debug_type(a0) + " and " + debug_type(a1),
                                )
                            var s = s_opt.value()
                            if s == Scalar.U32 and (
                                (lo[0] and has_negative_abstract_int(args[0], consts))
                                or (ro[0] and has_negative_abstract_int(args[1], consts))
                            ):
                                raise WgslError.at(span, "dot() cannot convert negative abstract integer to u32")
                            return Type.Scalar(s)
                        raise WgslError.at(
                            span, "dot() requires matching numeric vectors, got " + debug_type(a0) + " and " + debug_type(a1)
                        )
                    case _:
                        raise WgslError.at(
                            span, "dot() requires matching numeric vectors, got " + debug_type(a0) + " and " + debug_type(a1)
                        )
            case _:
                raise WgslError.at(
                    span, "dot() requires matching numeric vectors, got " + debug_type(a0) + " and " + debug_type(a1)
                )
    if (callee == "distance" and len(args) == n and n == 2) or (callee == "length" and len(args) == n and n == 1):
        var has_f16 = False
        var has_other = False
        for idx in range(len(args)):
            var ty = arg_tys[idx]
            var ao = operand_abstractness(ty, args[idx], consts)
            if not ao[1]:
                match ty:
                    case Type.Scalar(Scalar.F16):
                        has_f16 = True
                    case Type.Vec(_, Scalar.F16):
                        has_f16 = True
                    case _:
                        has_other = True
        if has_f16 and not has_other:
            return Type.Scalar(Scalar.F16)
        return Type.Scalar(Scalar.F32)
    if callee == "determinant" and n == 1:
        match _first_or_f32(arg_tys):
            case Type.Mat(c, r, s):
                if c == r:
                    return Type.Scalar(s)
                raise WgslError.at(span, "determinant() requires a square matrix, got " + debug_type(arg_tys[0]))
            case _:
                raise WgslError.at(span, "determinant() requires a square matrix, got " + debug_type(arg_tys[0]))
    if callee == "transpose" and n == 1:
        match _first_or_f32(arg_tys):
            case Type.Mat(c, r, s):
                return Type.Mat(r, c, s)
            case _:
                raise WgslError.at(span, "transpose() requires a matrix, got " + debug_type(arg_tys[0]))
    if callee == "sign" and n == 1:
        var f = _first_or_f32(arg_tys)
        match f:
            case Type.Scalar(s):
                if s == Scalar.F32 or s == Scalar.F16 or s == Scalar.I32:
                    return f
            case Type.Vec(_, s):
                if s == Scalar.F32 or s == Scalar.F16 or s == Scalar.I32:
                    return f
            case _:
                pass
        raise WgslError.at(span, "sign() requires float or signed integer operand, got " + debug_type(f))
    if n == 1 and _is_same_width1(callee):
        return _first_or_f32(arg_tys)
    if callee == "atan2" and n == 2:
        var t0 = arg_tys[0]
        var t1 = arg_tys[1]
        match t0:
            case Type.Vec(vn, vs):
                if vs == Scalar.F16:
                    return Type.Vec(vn, Scalar.F16)
                return Type.Vec(vn, Scalar.F32)
            case _:
                pass
        match t1:
            case Type.Vec(vn2, vs2):
                if vs2 == Scalar.F16:
                    return Type.Vec(vn2, Scalar.F16)
                return Type.Vec(vn2, Scalar.F32)
            case _:
                pass
        match t0:
            case Type.Scalar(Scalar.F16):
                return Type.Scalar(Scalar.F16)
            case _:
                pass
        match t1:
            case Type.Scalar(Scalar.F16):
                return Type.Scalar(Scalar.F16)
            case _:
                pass
        return Type.Scalar(Scalar.F32)
    if (callee == "min" or callee == "max" or callee == "pow" or callee == "step") and n == 2:
        return _vec_or_first(arg_tys)
    if (callee == "ldexp" or callee == "reflect") and n == 2:
        return _first_or_f32(arg_tys)
    if (callee == "clamp" or callee == "fma" or callee == "mix" or callee == "smoothstep") and n == 3:
        return _vec_or_first(arg_tys)
    if (callee == "faceForward" or callee == "refract" or callee == "extractBits") and n == 3:
        return _first_or_f32(arg_tys)
    if callee == "insertBits" and n == 4:
        return _first_or_f32(arg_tys)
    if callee == "arrayLength":
        validate_array_length_call(arg_tys, span)
        return Type.Scalar(Scalar.U32)
    if (
        callee == "pack2x16float"
        or callee == "pack2x16snorm"
        or callee == "pack2x16unorm"
        or callee == "pack4x8snorm"
        or callee == "pack4x8unorm"
        or callee == "textureNumLevels"
        or callee == "textureNumLayers"
        or callee == "textureNumSamples"
    ):
        return Type.Scalar(Scalar.U32)
    if callee == "unpack2x16float" or callee == "unpack2x16snorm" or callee == "unpack2x16unorm":
        return Type.Vec(2, Scalar.F32)
    if callee == "unpack4x8snorm" or callee == "unpack4x8unorm":
        return Type.Vec(4, Scalar.F32)
    if callee == "textureDimensions" and (n == 1 or n == 2):
        var f0 = _first_or_f32(arg_tys)
        match f0:
            case Type.Texture3d(_):
                return Type.Vec(3, Scalar.U32)
            case _:
                return Type.Vec(2, Scalar.U32)
    if callee == "textureStore" or callee == "workgroupBarrier" or callee == "storageBarrier" or callee == "textureBarrier":
        return Type.Void()
    return None


def _is_same_width1(callee: String) -> Bool:
    return (
        callee == "abs"
        or callee == "acos"
        or callee == "acosh"
        or callee == "asin"
        or callee == "asinh"
        or callee == "atanh"
        or callee == "ceil"
        or callee == "cos"
        or callee == "cosh"
        or callee == "degrees"
        or callee == "exp"
        or callee == "exp2"
        or callee == "floor"
        or callee == "fract"
        or callee == "inverseSqrt"
        or callee == "log"
        or callee == "log2"
        or callee == "normalize"
        or callee == "radians"
        or callee == "round"
        or callee == "sin"
        or callee == "sqrt"
        or callee == "tan"
        or callee == "tanh"
        or callee == "trunc"
        or callee == "countLeadingZeros"
        or callee == "countOneBits"
        or callee == "countTrailingZeros"
        or callee == "firstLeadingBit"
        or callee == "firstTrailingBit"
        or callee == "reverseBits"
    )


def resolve_type_ctor(
    callee: String,
    template_args: List[TemplateArg],
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    aliases: Dict[String, Type],
    structs: Dict[String, StructLayout],
    first_ty: Optional[Type],
    array_ty: Optional[Type],
    span: Span,
) raises WgslError -> Optional[Type]:
    """Constructor and conversion typing (upstream resolve_type_ctor).

    `first_ty` is the resolved first template type argument; `array_ty` is the resolved
    `array<...>` template type. The caller resolves both only for the callee names that use them."""
    var sc = _scalar_ctor_of(callee)
    if sc:
        if len(args) > 1:
            raise WgslError.at(
                span,
                "scalar constructor '" + callee + "' expects 0 or 1 arguments, got " + String(len(args)),
            )
        return Type.Scalar(sc.value())
    var named_vec = _named_vec_of(callee)
    if named_vec:
        var nt = named_vec.value()
        match nt:
            case Type.Mat(c, r, s):
                validate_mat_ctor_args(c, r, s, args, arg_tys, consts, span)
            case Type.Vec(n, s):
                _ = validate_vec_ctor_args(n, s, True, args, arg_tys, consts, span)
            case _:
                pass
        return nt
    if callee == "vec2" or callee == "vec3" or callee == "vec4":
        if len(template_args) > 1:
            raise WgslError.at(
                span,
                callee + "<> expects at most 1 template argument, got " + String(len(template_args)),
            )
        var n = UInt8(Int(callee.as_bytes()[3]) - ord("0"))
        var has_explicit = False
        var hint = Scalar.F32
        if len(template_args) == 1:
            match template_args[0]:
                case TemplateArg.TypeArg(_):
                    if not first_ty:
                        raise WgslError.at(span, "vector element type must be scalar")
                    match first_ty.value():
                        case Type.Scalar(s):
                            has_explicit = True
                            hint = s
                        case _:
                            raise WgslError.at(span, "vector element type must be scalar")
                case _:
                    raise WgslError.at(span, callee + "<> requires a scalar type argument")
        elif len(arg_tys) > 0:
            hint = scalar_of_ty(arg_tys[0])
        var s2 = validate_vec_ctor_args(n, hint, has_explicit, args, arg_tys, consts, span)
        return Type.Vec(n, s2)
    var dims = parse_mat_dims(callee)
    if dims:
        var d = dims.value()
        var c = d[0]
        var r = d[1]
        if len(template_args) > 1:
            raise WgslError.at(
                span,
                callee + "<> expects at most 1 template argument, got " + String(len(template_args)),
            )
        var s3: Scalar
        if len(template_args) == 1:
            match template_args[0]:
                case TemplateArg.TypeArg(_):
                    if not first_ty:
                        raise WgslError.at(span, "matrix element type must be floating-point")
                    match first_ty.value():
                        case Type.Scalar(s):
                            s3 = s
                        case _:
                            raise WgslError.at(span, "matrix element type must be floating-point")
                case _:
                    raise WgslError.at(span, callee + "<> requires a floating-point scalar type argument")
        elif len(arg_tys) == 0:
            s3 = Scalar.F32
        else:
            var first_s = scalar_of_ty(arg_tys[0])
            if first_s == Scalar.F16:
                s3 = Scalar.F16
            elif first_s == Scalar.F32:
                s3 = Scalar.F32
            elif len(args) > 0 and is_abstract_int_expr_in(consts, args[0]):
                s3 = Scalar.F32
            else:
                raise WgslError.at(
                    span, "matrix element type must be floating-point, got " + scalar_str(first_s)
                )
        if not (s3 == Scalar.F32 or s3 == Scalar.F16):
            raise WgslError.at(span, "matrix element type must be floating-point, got " + scalar_str(s3))
        validate_mat_ctor_args(c, r, s3, args, arg_tys, consts, span)
        return Type.Mat(c, r, s3)
    var al = aliases.get(callee)
    if al:
        var ty = al.value()
        match ty:
            case Type.Scalar(_):
                if len(args) > 1:
                    raise WgslError.at(
                        span,
                        "scalar constructor '" + callee + "' expects 0 or 1 arguments, got " + String(len(args)),
                    )
            case Type.Mat(c2, r2, s2):
                validate_mat_ctor_args(c2, r2, s2, args, arg_tys, consts, span)
            case Type.Vec(n2, s4):
                _ = validate_vec_ctor_args(n2, s4, True, args, arg_tys, consts, span)
            case Type.Struct(sn):
                var sl = structs.get(sn)
                if sl:
                    validate_struct_ctor_args(callee, sl.value(), args, arg_tys, consts, span)
            case Type.Array(e, l, _):
                _ = validate_array_ctor_args(e[], l, args, arg_tys, consts, span)
            case _:
                pass
        return ty
    if callee == "array":
        if len(template_args) > 0:
            if not array_ty:
                raise WgslError.at(span, "array<> requires element type")
            var at = array_ty.value()
            match at:
                case Type.Array(e, tpl_len, _):
                    var ln = validate_array_ctor_args(e[], tpl_len, args, arg_tys, consts, span)
                    return Type.Array(e, Optional[UInt32](ln), 0)
                case _:
                    raise WgslError.at(span, "array<> requires element type")
        var elem = infer_array_ctor_elem(args, arg_tys, consts, span)
        if contains_runtime_sized_array(structs, elem):
            raise WgslError.at(span, "array element type cannot contain a runtime-sized array")
        return Type.Array(ArcPointer(elem), Optional[UInt32](UInt32(len(arg_tys))), 0)
    if callee == "bitcast":
        if len(template_args) > 0 and first_ty:
            return first_ty.value()
        return Type.Scalar(Scalar.F32)
    return None


def _scalar_ctor_of(callee: String) -> Optional[Scalar]:
    if callee == "bool":
        return Scalar.Bool
    if callee == "i32":
        return Scalar.I32
    if callee == "u32":
        return Scalar.U32
    if callee == "f16":
        return Scalar.F16
    if callee == "f32":
        return Scalar.F32
    return None


def _named_vec_of(callee: String) -> Optional[Type]:
    if callee == "vec2f":
        return Type.Vec(2, Scalar.F32)
    if callee == "vec3f":
        return Type.Vec(3, Scalar.F32)
    if callee == "vec4f":
        return Type.Vec(4, Scalar.F32)
    if callee == "vec2u":
        return Type.Vec(2, Scalar.U32)
    if callee == "vec3u":
        return Type.Vec(3, Scalar.U32)
    if callee == "vec4u":
        return Type.Vec(4, Scalar.U32)
    if callee == "vec2i":
        return Type.Vec(2, Scalar.I32)
    if callee == "vec3i":
        return Type.Vec(3, Scalar.I32)
    if callee == "vec4i":
        return Type.Vec(4, Scalar.I32)
    if callee == "vec2h":
        return Type.Vec(2, Scalar.F16)
    if callee == "vec3h":
        return Type.Vec(3, Scalar.F16)
    if callee == "vec4h":
        return Type.Vec(4, Scalar.F16)
    var alias_mat = parse_mat_alias(callee)
    if alias_mat:
        var m = alias_mat.value()
        return Type.Mat(m[0], m[1], m[2])
    return None


comptime _Flow = Tuple[Bool, Bool]  # (may_fall, may_break)


def _flow_of_block(stmts: List[Stmt]) -> _Flow:
    var may_break = False
    for s in stmts:
        var f = _flow_of_stmt(s)
        may_break = may_break or f[1]
        if not f[0]:
            return (False, may_break)
    return (True, may_break)


def _flow_of_stmt(stmt: Stmt) -> _Flow:
    match stmt:
        case Stmt.Return(_, _):
            return (False, False)
        case Stmt.Continue(_):
            return (False, False)
        case Stmt.Break(_):
            return (False, True)
        case Stmt.Block(inner):
            return _flow_of_block(inner)
        case Stmt.If(_, then_body, else_body, _):
            var tf = _flow_of_block(then_body)
            if else_body:
                var ef = _flow_of_block(else_body.value())
                return (tf[0] or ef[0], tf[1] or ef[1])
            return (True, tf[1])
        case Stmt.Switch(_, cases, _):
            var has_default = False
            for c in cases:
                if c.is_default:
                    has_default = True
            var may_fall = not has_default
            for c in cases:
                var f = _flow_of_block(c.body)
                may_fall = may_fall or f[0] or f[1]
            return (may_fall, False)
        case Stmt.Loop(body, continuing, _):
            var bf = _flow_of_block(body)
            var cf_break = False
            if continuing:
                cf_break = _flow_of_block(continuing.value())[1]
            return (bf[1] or cf_break, False)
        case _:
            return (True, False)


def block_always_returns(stmts: List[Stmt]) -> Bool:
    return not _flow_of_block(stmts)[0]
