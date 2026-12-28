# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/mod.rs (types), crates/rune-wgsl/src/check/eval.rs (MAX_CHECK_DEPTH), crates/rune-wgsl/src/check/ops.rs (abstractness helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared check types and helpers: the import-cycle breaker of the check module.

Upstream check/mod, eval, ops, matrix, body and io import each other. Mojo has no cyclic
imports, so every type those files share lives here (Scalar, Type, ConstValue, layout and
entry-point records, the CheckCtx data tables) together with the pure helpers that only need
those types. Behaviour functions that need a table take it as an explicit argument instead of
a CheckCtx or a closure: `consts` is a Dict[String, ConstValue] that already holds the scalar
constants visible at the call site (module consts plus local const bindings)."""

from std.collections import Dict, Set
from std.memory import ArcPointer

from rune_wgsl.ast import AccessMode, AddressSpace, BinOp, Expr, Literal, TemplateArg, TypeExpr, UnOp
from rune_wgsl.lexer import WgslError
from rune_wgsl.lib import WgslStage


comptime MAX_CHECK_DEPTH: UInt32 = 256
comptime MAX_TYPE_DEPTH: Int = 64
comptime AbsVec = Tuple[Bool, Bool]  # (abstract int, abstract float) flags of a vector const


enum Scalar(Copyable, ImplicitlyCopyable, Equatable):
    """Scalar element type."""

    case Bool
    case I32
    case U32
    case F32
    case F16

    def size(self) -> UInt32:
        if self == Scalar.F16:
            return 2
        return 4


def scalar_str(s: Scalar) -> String:
    if s == Scalar.Bool:
        return "Bool"
    if s == Scalar.I32:
        return "I32"
    if s == Scalar.U32:
        return "U32"
    if s == Scalar.F32:
        return "F32"
    return "F16"


union Type(Copyable, ImplicitlyCopyable):
    """Resolved WGSL type (upstream enum Type)."""

    case Void()
    case Scalar(Scalar)
    case Vec(UInt8, Scalar)
    case Mat(UInt8, UInt8, Scalar)
    case Array(ArcPointer[Type], Optional[UInt32], UInt32)  # elem, len, stride
    case Struct(String)
    case Atomic(Scalar)
    case Texture2d(Scalar)
    case Texture3d(Scalar)
    case Texture2dArray(Scalar)
    case TextureCube(Scalar)
    case TextureDepth2d()
    case TextureStorage2d(String, AccessMode)  # format, access
    case TextureExternal()
    case Sampler()
    case SamplerComparison()
    case Ptr(AddressSpace, ArcPointer[Type], AccessMode)  # space, inner, access

    def __eq__(self, other: Self) -> Bool:
        return type_eq(self, other)


def _access_eq(a: AccessMode, b: AccessMode) -> Bool:
    return a == b


def _space_eq(a: AddressSpace, b: AddressSpace) -> Bool:
    return a == b


def type_eq(a: Type, b: Type) -> Bool:
    """Structural equality (upstream derives PartialEq on Type)."""
    match a:
        case Type.Void():
            return b == Type.Void()
        case Type.Scalar(s):
            match b:
                case Type.Scalar(t):
                    return s == t
                case _:
                    return False
        case Type.Vec(n, s):
            match b:
                case Type.Vec(m, t):
                    return n == m and s == t
                case _:
                    return False
        case Type.Mat(c, r, s):
            match b:
                case Type.Mat(c2, r2, t):
                    return c == c2 and r == r2 and s == t
                case _:
                    return False
        case Type.Array(e, n, st):
            match b:
                case Type.Array(e2, n2, st2):
                    return st == st2 and n == n2 and type_eq(e[], e2[])
                case _:
                    return False
        case Type.Struct(name):
            match b:
                case Type.Struct(name2):
                    return name == name2
                case _:
                    return False
        case Type.Atomic(s):
            match b:
                case Type.Atomic(t):
                    return s == t
                case _:
                    return False
        case Type.Texture2d(s):
            match b:
                case Type.Texture2d(t):
                    return s == t
                case _:
                    return False
        case Type.Texture3d(s):
            match b:
                case Type.Texture3d(t):
                    return s == t
                case _:
                    return False
        case Type.Texture2dArray(s):
            match b:
                case Type.Texture2dArray(t):
                    return s == t
                case _:
                    return False
        case Type.TextureCube(s):
            match b:
                case Type.TextureCube(t):
                    return s == t
                case _:
                    return False
        case Type.TextureDepth2d():
            return b == Type.TextureDepth2d()
        case Type.TextureStorage2d(f, acc):
            match b:
                case Type.TextureStorage2d(f2, acc2):
                    return f == f2 and _access_eq(acc, acc2)
                case _:
                    return False
        case Type.TextureExternal():
            return b == Type.TextureExternal()
        case Type.Sampler():
            return b == Type.Sampler()
        case Type.SamplerComparison():
            return b == Type.SamplerComparison()
        case Type.Ptr(sp, inner, acc):
            match b:
                case Type.Ptr(sp2, inner2, acc2):
                    return _space_eq(sp, sp2) and _access_eq(acc, acc2) and type_eq(inner[], inner2[])
                case _:
                    return False


def type_is_void(t: Type) -> Bool:
    match t:
        case Type.Void():
            return True
        case _:
            return False


def type_is_bool(t: Type) -> Bool:
    return t == Type.Scalar(Scalar.Bool)


def binop_str(op: BinOp) -> String:
    if op == BinOp.Add:
        return "Add"
    if op == BinOp.Sub:
        return "Sub"
    if op == BinOp.Mul:
        return "Mul"
    if op == BinOp.Div:
        return "Div"
    if op == BinOp.Mod:
        return "Mod"
    if op == BinOp.BitAnd:
        return "BitAnd"
    if op == BinOp.BitOr:
        return "BitOr"
    if op == BinOp.BitXor:
        return "BitXor"
    if op == BinOp.Shl:
        return "Shl"
    if op == BinOp.Shr:
        return "Shr"
    if op == BinOp.Eq:
        return "Eq"
    if op == BinOp.Ne:
        return "Ne"
    if op == BinOp.Lt:
        return "Lt"
    if op == BinOp.Le:
        return "Le"
    if op == BinOp.Gt:
        return "Gt"
    if op == BinOp.Ge:
        return "Ge"
    if op == BinOp.LogAnd:
        return "LogAnd"
    return "LogOr"


def debug_type(t: Type) -> String:
    """Readable form of a Type for diagnostics (upstream uses Rust Debug)."""
    match t:
        case Type.Void():
            return "Void"
        case Type.Scalar(s):
            return "Scalar(" + scalar_str(s) + ")"
        case Type.Vec(n, s):
            return "Vec(" + String(n) + ", " + scalar_str(s) + ")"
        case Type.Mat(c, r, s):
            return "Mat(" + String(c) + ", " + String(r) + ", " + scalar_str(s) + ")"
        case Type.Array(e, n, st):
            var len_s = String("None")
            if n:
                len_s = String(n.value())
            return "Array(elem: " + debug_type(e[]) + ", len: " + len_s + ", stride: " + String(st) + ")"
        case Type.Struct(name):
            return "Struct(" + name + ")"
        case Type.Atomic(s):
            return "Atomic(" + scalar_str(s) + ")"
        case Type.Texture2d(s):
            return "Texture2d(" + scalar_str(s) + ")"
        case Type.Texture3d(s):
            return "Texture3d(" + scalar_str(s) + ")"
        case Type.Texture2dArray(s):
            return "Texture2dArray(" + scalar_str(s) + ")"
        case Type.TextureCube(s):
            return "TextureCube(" + scalar_str(s) + ")"
        case Type.TextureDepth2d():
            return "TextureDepth2d"
        case Type.TextureStorage2d(f, _):
            return "TextureStorage2d(" + f + ")"
        case Type.TextureExternal():
            return "TextureExternal"
        case Type.Sampler():
            return "Sampler"
        case Type.SamplerComparison():
            return "SamplerComparison"
        case Type.Ptr(_, inner, _):
            return "Ptr(" + debug_type(inner[]) + ")"


union ConstValue(Copyable, ImplicitlyCopyable):
    """Evaluated compile-time constant scalar value."""

    case Bool(Bool)
    case U32(UInt32)
    case I32(Int32)
    case F32(Float32)
    case AbstractInt(Int)
    case AbstractFloat(Float64)


def const_as_u32(v: ConstValue) -> Optional[UInt32]:
    match v:
        case ConstValue.U32(x):
            return x
        case ConstValue.I32(x):
            if x < 0:
                return None
            return UInt32(x)
        case ConstValue.AbstractInt(x):
            return try_u32(x)
        case _:
            return None


def const_as_i32(v: ConstValue) -> Optional[Int32]:
    match v:
        case ConstValue.I32(x):
            return x
        case ConstValue.U32(x):
            return try_i32_from_int(Int(x))
        case ConstValue.AbstractInt(x):
            return try_i32_from_int(x)
        case _:
            return None


def const_as_f32(v: ConstValue) -> Optional[Float32]:
    match v:
        case ConstValue.F32(x):
            return x
        case ConstValue.U32(x):
            return Float32(x)
        case ConstValue.I32(x):
            return Float32(x)
        case ConstValue.AbstractFloat(x):
            return Float32(x)
        case ConstValue.AbstractInt(x):
            return Float32(x)
        case _:
            return None


def const_as_bool(v: ConstValue) -> Optional[Bool]:
    match v:
        case ConstValue.Bool(x):
            return x
        case _:
            return None


def try_u32(v: Int) -> Optional[UInt32]:
    if v < 0 or v > 4294967295:
        return None
    return UInt32(v)


def try_i32_from_int(v: Int) -> Optional[Int32]:
    if v < -2147483648 or v > 2147483647:
        return None
    return Int32(v)


enum InterpolationType(Copyable, ImplicitlyCopyable, Equatable):
    """WGSL `@interpolate(...)` interpolation type."""

    case Flat
    case Perspective
    case Linear


enum InterpolationSampling(Copyable, ImplicitlyCopyable, Equatable):
    """WGSL `@interpolate(..., sampling)` sampling mode."""

    case Center
    case Centroid
    case Sample
    case First
    case Either


union FieldBinding(Copyable, ImplicitlyCopyable):
    """Field-level I/O binding attribute (`@location`, `@builtin`, `@blend_src`)."""

    case Location(UInt32, Optional[UInt32])  # location, blend_src
    case Builtin(String)


def field_binding_is_location(b: Optional[FieldBinding]) -> Bool:
    if not b:
        return False
    match b.value():
        case FieldBinding.Location(_, _):
            return True
        case _:
            return False


@fieldwise_init
struct FieldLayout(Copyable, Movable):
    """Layout metadata for one field inside a WGSL struct."""

    var name: String
    var offset: UInt32
    var size: UInt32
    var align: UInt32
    var ty: Type
    var binding: Optional[FieldBinding]
    var interpolation: Optional[InterpolationType]
    var sampling: Optional[InterpolationSampling]
    var invariant: Bool


@fieldwise_init
struct StructLayout(Copyable, Movable):
    """Exact WGSL/std140/std430 memory layout for a struct declaration."""

    var name: String
    var size: UInt32
    var align: UInt32
    var fields: List[FieldLayout]


@fieldwise_init
struct EntryPointIo(Copyable, Movable):
    """Reflected I/O metadata for a single entry-point parameter or return value."""

    var name: Optional[String]
    var ty: Type
    var binding: Optional[FieldBinding]
    var interpolation: Optional[InterpolationType]
    var sampling: Optional[InterpolationSampling]
    var invariant: Bool


@fieldwise_init
struct EntryPointInfo(Copyable, Movable):
    """Reflected entry-point metadata."""

    var name: String
    var stage: WgslStage
    var workgroup_size: List[UInt32]  # always 3 entries
    var input_locations: List[UInt32]
    var output_locations: List[UInt32]
    var inputs: List[EntryPointIo]
    var output: Optional[EntryPointIo]


@fieldwise_init
struct GlobalBindingInfo(Copyable, Movable):
    """Reflected `@group/@binding` or `var<immediate>` global variable."""

    var name: String
    var space: AddressSpace
    var access: Optional[AccessMode]
    var group: Optional[UInt32]
    var binding: Optional[UInt32]
    var ty: Type


@fieldwise_init
struct OverrideInfo(Copyable, Movable):
    """Declared type and evaluated default of one `override` declaration."""

    var ty: Type
    var default_value: Optional[ConstValue]


@fieldwise_init
struct CheckCtx(Copyable, Movable):
    """Module-scope tables built by order.resolve_module_declarations and read by every check pass.

    Upstream CheckCtx also carries methods; those are free functions in matrix.mojo (type
    resolution and layout) and eval.mojo (constant evaluation), each taking the tables explicitly."""

    var aliases: Dict[String, Type]
    var alias_depths: Dict[String, Int]
    var structs: Dict[String, StructLayout]
    var uniform_structs: Dict[String, StructLayout]
    var consts: Dict[String, ConstValue]
    var composite_consts: Set[String]
    var f16_consts: Set[String]
    var overrides: Dict[String, OverrideInfo]
    var dual_enabled: Bool


def new_check_ctx(dual_enabled: Bool) -> CheckCtx:
    return CheckCtx(
        Dict[String, Type](),
        Dict[String, Int](),
        Dict[String, StructLayout](),
        Dict[String, StructLayout](),
        Dict[String, ConstValue](),
        Set[String](),
        Set[String](),
        Dict[String, OverrideInfo](),
        dual_enabled,
    )


def checked_round_up(val: UInt32, align: UInt32) raises WgslError -> UInt32:
    if align <= 1:
        return val
    var rem = val % align
    if rem == 0:
        return val
    var sum = UInt64(val) + UInt64(align - rem)
    if sum > 4294967295:
        raise WgslError.msg("WGSL layout byte offset overflowed u32")
    return UInt32(sum)


def round_up(val: UInt32, align: UInt32) -> UInt32:
    try:
        return checked_round_up(val, align)
    except:
        return 4294967295


def parse_mat_dims(name: String) -> Optional[Tuple[UInt8, UInt8]]:
    """Parses `matCxR` (C, R in 2..4)."""
    var b = name.as_bytes()
    if len(b) != 6:
        return None
    if b[0] != UInt8(ord("m")) or b[1] != UInt8(ord("a")) or b[2] != UInt8(ord("t")):
        return None
    if b[4] != UInt8(ord("x")):
        return None
    var c = b[3]
    var r = b[5]
    if c < UInt8(ord("2")) or c > UInt8(ord("4")):
        return None
    if r < UInt8(ord("2")) or r > UInt8(ord("4")):
        return None
    return (UInt8(Int(c) - ord("0")), UInt8(Int(r) - ord("0")))


def parse_mat_alias(name: String) -> Optional[Tuple[UInt8, UInt8, Scalar]]:
    """Parses `matCxRf` / `matCxRh`."""
    var b = name.as_bytes()
    var n = len(b)
    if n < 2:
        return None
    var last = b[n - 1]
    var scalar: Scalar
    if last == UInt8(ord("f")):
        scalar = Scalar.F32
    elif last == UInt8(ord("h")):
        scalar = Scalar.F16
    else:
        return None
    var base = String(name[byte=0 : n - 1])
    var dims = parse_mat_dims(base)
    if not dims:
        return None
    var d = dims.value()
    return (d[0], d[1], scalar)


def types_eq_ignoring_zero_stride(a: Type, b: Type) -> Bool:
    if a == b:
        return True
    match a:
        case Type.Array(e1, l1, s1):
            match b:
                case Type.Array(e2, l2, s2):
                    if l1 != l2:
                        return False
                    if not (s1 == 0 or s2 == 0):
                        return False
                    return types_eq_ignoring_zero_stride(e1[], e2[])
                case _:
                    return False
        case _:
            return False


def abstract_int_vec_names_none(name: String) -> Tuple[Bool, Bool]:
    return (False, False)


def is_abstract_int_expr_in(consts: Dict[String, ConstValue], expr: Expr) -> Bool:
    """True when `expr` is an abstract-integer expression (upstream is_abstract_int_expr_in)."""
    match expr:
        case Expr.Lit(lit):
            match lit:
                case Literal.Int(_, suf):
                    return not suf
                case _:
                    return False
        case Expr.Ident(name):
            var v = consts.get(name)
            if not v:
                return False
            match v.value():
                case ConstValue.AbstractInt(_):
                    return True
                case _:
                    return False
        case Expr.Unary(op, inner):
            if op == UnOp.Neg or op == UnOp.BitNot:
                return is_abstract_int_expr_in(consts, inner[])
            return False
        case Expr.Binary(op, left, right):
            if (
                op == BinOp.Add
                or op == BinOp.Sub
                or op == BinOp.Mul
                or op == BinOp.Div
                or op == BinOp.Mod
                or op == BinOp.BitAnd
                or op == BinOp.BitOr
                or op == BinOp.BitXor
                or op == BinOp.Shl
                or op == BinOp.Shr
            ):
                return is_abstract_int_expr_in(consts, left[]) and is_abstract_int_expr_in(consts, right[])
            return False
        case _:
            return False


def is_abstract_float_expr_in(consts: Dict[String, ConstValue], expr: Expr) -> Bool:
    """True when `expr` is an abstract-float expression (upstream is_abstract_float_expr_in)."""
    match expr:
        case Expr.Lit(lit):
            match lit:
                case Literal.Float(_, suf):
                    return not suf
                case Literal.Int(_, suf):
                    return not suf
                case _:
                    return False
        case Expr.Ident(name):
            var v = consts.get(name)
            if not v:
                return False
            match v.value():
                case ConstValue.AbstractFloat(_):
                    return True
                case ConstValue.AbstractInt(_):
                    return True
                case _:
                    return False
        case Expr.Unary(op, inner):
            if op == UnOp.Neg:
                return is_abstract_float_expr_in(consts, inner[])
            if op == UnOp.BitNot:
                return is_abstract_int_expr_in(consts, inner[])
            return False
        case Expr.Binary(op, left, right):
            if op == BinOp.Add or op == BinOp.Sub or op == BinOp.Mul or op == BinOp.Div or op == BinOp.Mod:
                return is_abstract_float_expr_in(consts, left[]) and is_abstract_float_expr_in(consts, right[])
            if (
                op == BinOp.BitAnd
                or op == BinOp.BitOr
                or op == BinOp.BitXor
                or op == BinOp.Shl
                or op == BinOp.Shr
            ):
                return is_abstract_int_expr_in(consts, left[]) and is_abstract_int_expr_in(consts, right[])
            return False
        case _:
            return False


def vec_abstractness_no_table(expr: Expr, consts: Dict[String, ConstValue]) -> Tuple[Bool, Bool]:
    """Vector abstractness with no abstract-vector table (upstream vec_abstractness with `|_| (false, false)`).

    Covers the constructor shape `vec2/vec3/vec4(args...)` whose arguments are all abstract."""
    match expr:
        case Expr.Call(callee, targs, args):
            if (callee == "vec2" or callee == "vec3" or callee == "vec4") and len(targs) == 0 and len(args) > 0:
                var ai = True
                var af = True
                for a in args:
                    var sai = is_abstract_int_expr_in(consts, a)
                    var saf = is_abstract_float_expr_in(consts, a)
                    var sub = vec_abstractness_no_table(a, consts)
                    ai = ai and (sai or sub[0])
                    af = af and (sai or saf or sub[1])
                return (ai, af)
            return (False, False)
        case _:
            return (False, False)


def is_abstract_int_vec_expr_in(consts: Dict[String, ConstValue], expr: Expr) -> Bool:
    return vec_abstractness_no_table(expr, consts)[0]


def types_compatible_with_expr_in(
    expected: Type, got: Type, expr: Expr, consts: Dict[String, ConstValue]
) -> Bool:
    """Whether a value of type `got` (produced by `expr`) may initialize `expected`."""
    if expected == got:
        return True
    if is_abstract_int_expr_in(consts, expr):
        match expected:
            case Type.Scalar(s):
                if s == Scalar.I32 or s == Scalar.U32 or s == Scalar.F32 or s == Scalar.F16:
                    return True
            case _:
                pass
    match expected:
        case Type.Scalar(es):
            match got:
                case Type.Scalar(gs):
                    if (es == Scalar.F32 or es == Scalar.F16) and (gs == Scalar.F32 or gs == Scalar.F16):
                        return True
                    return False
                case _:
                    return False
        case Type.Vec(en, es):
            match got:
                case Type.Vec(gn, gs):
                    if en == gn and (es == Scalar.F32 or es == Scalar.F16) and (gs == Scalar.F32 or gs == Scalar.F16):
                        return True
                    if (
                        en == gn
                        and (es == Scalar.U32 or es == Scalar.F32 or es == Scalar.F16)
                        and gs == Scalar.I32
                        and is_abstract_int_vec_expr_in(consts, expr)
                    ):
                        return True
                    return False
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
