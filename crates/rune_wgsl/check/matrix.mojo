# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/matrix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Type resolution, layout helpers, const cycle detection, call-graph checks, and strict matrix
binary validation.

Upstream methods on CheckCtx that matrix.rs calls (resolve_type_at_depth, size_and_align_for,
attr_u32, resolve_ptr_type, apply_uniform_array_stride) are free functions here, taking the
CheckCtx tables as an argument. They live in this module because resolve_ptr_type and
apply_uniform_array_stride recurse into the type resolver. resolve_const_types (which needs a
BodyChecker probe) lives in body.mojo."""

from std.collections import Dict, Set
from std.memory import ArcPointer

from rune_wgsl.ast import (
    AccessMode,
    AddressSpace,
    AssignOp,
    AttrArg,
    Attribute,
    AliasDecl,
    BinOp,
    ConstDecl,
    Expr,
    FnDecl,
    Literal,
    Module,
    Stmt,
    StructDecl,
    TemplateArg,
    TypeExpr,
    UnOp,
    is_entry_point_fn,
)
from rune_wgsl.check.eval import eval_const_in
from rune_wgsl.check.io import resolve_storage_texture
from rune_wgsl.check.shared_types_103_3 import (
    CheckCtx,
    const_as_u32,
    ConstValue,
    MAX_CHECK_DEPTH,
    MAX_TYPE_DEPTH,
    Scalar,
    StructLayout,
    Type,
    binop_str,
    checked_round_up,
    debug_type,
    is_abstract_float_expr_in,
    is_abstract_int_expr_in,
    is_abstract_int_vec_expr_in,
    parse_mat_alias,
    parse_mat_dims,
    scalar_str,
    try_u32,
    types_compatible_with_expr_in,
)
from rune_wgsl.lexer import Span, WgslError


def contains_runtime_sized_array(structs: Dict[String, StructLayout], ty: Type) -> Bool:
    match ty:
        case Type.Array(elem, len_opt, _):
            if not len_opt:
                return True
            return contains_runtime_sized_array(structs, elem[])
        case Type.Struct(name):
            var sl = structs.get(name)
            if not sl:
                return False
            var fields = sl.value().fields.copy()
            if len(fields) == 0:
                return False
            return contains_runtime_sized_array(structs, fields[len(fields) - 1].ty)
        case _:
            return False


def resolve_field_align_size(
    base_size: UInt32,
    base_align: UInt32,
    explicit_align: Optional[UInt32],
    explicit_size: Optional[UInt32],
    is_runtime_array: Bool,
    span: Span,
) raises WgslError -> Tuple[UInt32, UInt32]:
    var align = base_align
    if explicit_align:
        var a = explicit_align.value()
        if a == 0 or (a & (a - 1)) != 0:
            raise WgslError.at(span, "@align(" + String(a) + ") must be a positive power of two")
        if a < base_align:
            raise WgslError.at(
                span,
                "@align(" + String(a) + ") is smaller than required alignment " + String(base_align),
            )
        align = a
    var size = base_size
    if explicit_size:
        var s = explicit_size.value()
        if is_runtime_array:
            raise WgslError.at(span, "@size cannot be applied to a runtime-sized array")
        if s < base_size:
            raise WgslError.at(span, "@size(" + String(s) + ") is smaller than required size " + String(base_size))
        size = s
    return (size, align)


def collect_space_structs(ast: Module, space: AddressSpace) -> Set[String]:
    """Struct names reachable from module globals declared in `space` (through aliases and fields)."""
    var struct_idx = Dict[String, Int]()
    for i in range(len(ast.structs)):
        struct_idx[ast.structs[i].name] = i
    var alias_idx = Dict[String, Int]()
    for i in range(len(ast.aliases)):
        alias_idx[ast.aliases[i].name] = i
    var visited_aliases = Set[String]()
    var visited_structs = Set[String]()
    var out = Set[String]()
    var work = List[TypeExpr]()
    for g in ast.globals:
        if g.space == space and g.ty:
            work.append(g.ty.value().copy())
    while len(work) > 0:
        var te = work.pop()
        match te:
            case TypeExpr.Named(name):
                var ai = alias_idx.get(name)
                if ai:
                    if name not in visited_aliases:
                        visited_aliases.add(name)
                        work.append(ast.aliases[ai.value()].ty.copy())
                else:
                    var si = struct_idx.get(name)
                    if si and name not in visited_structs:
                        visited_structs.add(name)
                        out.add(name)
                        var decl = ast.structs[si.value()].copy()
                        for f in decl.fields:
                            work.append(f.ty.copy())
            case TypeExpr.Template(_, args):
                for arg in args:
                    match arg:
                        case TemplateArg.TypeArg(inner):
                            work.append(inner.copy())
                        case _:
                            pass
    return out^


def size_and_align_for(ctx: CheckCtx, ty: Type, in_uniform: Bool) raises WgslError -> Tuple[UInt32, UInt32]:
    match ty:
        case Type.Scalar(s):
            return (s.size(), s.size())
        case Type.Atomic(s):
            return (s.size(), s.size())
        case Type.Vec(n, s):
            var ss = s.size()
            var align: UInt32
            if n == 3:
                align = ss * 4
            else:
                align = ss * UInt32(n)
            return (ss * UInt32(n), align)
        case Type.Mat(cols, rows, s):
            var col = size_and_align_for(ctx, Type.Vec(rows, s), in_uniform)
            var col_align = col[1]
            var col_stride = checked_round_up(s.size() * UInt32(rows), col_align)
            var total = UInt64(col_stride) * UInt64(cols)
            if total > 4294967295:
                raise WgslError.msg("matrix size overflowed u32")
            return (UInt32(total), col_align)
        case Type.Array(elem, len_opt, stride):
            var ea = size_and_align_for(ctx, elem[], in_uniform)
            var size: UInt32
            if len_opt:
                var prod = UInt64(stride) * UInt64(len_opt.value())
                if prod > 4294967295:
                    raise WgslError.msg("array byte size overflowed u32")
                size = UInt32(prod)
            else:
                size = stride
            return (size, ea[1])
        case Type.Struct(name):
            if in_uniform:
                var u = ctx.uniform_structs.get(name)
                if u:
                    return (u.value().size, u.value().align)
            var s = ctx.structs.get(name)
            if s:
                return (s.value().size, s.value().align)
            return (0, 1)
        case _:
            return (0, 1)


def resolve_scalar_arg(
    ctx: CheckCtx, name: String, args: List[TemplateArg], span: Span, depth: Int
) raises WgslError -> Scalar:
    if len(args) != 1:
        raise WgslError.at(span, name + "<> expects 1 template argument, got " + String(len(args)))
    match args[0]:
        case TemplateArg.TypeArg(te):
            var resolved = resolve_type_at_depth(ctx, te, span, False, depth + 1)[0]
            match resolved:
                case Type.Scalar(s):
                    return s
                case _:
                    raise WgslError.at(span, "expected scalar type, found " + debug_type(resolved))
        case _:
            raise WgslError.at(span, "expected scalar type argument")


def resolve_sampled_scalar(
    ctx: CheckCtx, name: String, args: List[TemplateArg], span: Span, depth: Int
) raises WgslError -> Scalar:
    var s = resolve_scalar_arg(ctx, name, args, span, depth)
    if s == Scalar.F32 or s == Scalar.I32 or s == Scalar.U32:
        return s
    raise WgslError.at(span, name + "<> requires f32, i32, or u32, got " + scalar_str(s))


def resolve_type_at_depth(
    ctx: CheckCtx, expr: TypeExpr, span: Span, in_uniform: Bool, depth: Int
) raises WgslError -> Tuple[Type, Int]:
    """Resolves a written type to a Type plus its alias nesting depth (upstream resolve_type_at_depth)."""
    if depth > MAX_TYPE_DEPTH:
        raise WgslError.at(span, "type nesting exceeds maximum depth")
    match expr:
        case TypeExpr.Named(name):
            var aliased = ctx.aliases.get(name)
            if aliased:
                var alias_depth = 0
                var ad = ctx.alias_depths.get(name)
                if ad:
                    alias_depth = ad.value()
                if depth + alias_depth > MAX_TYPE_DEPTH:
                    raise WgslError.at(span, "type nesting exceeds maximum depth")
                var ty = aliased.value()
                if in_uniform:
                    ty = apply_uniform_array_stride(ctx, ty)
                return (ty, alias_depth)
            if name in ctx.structs:
                return (Type.Struct(name), 0)
            if name == "bool":
                return (Type.Scalar(Scalar.Bool), 0)
            if name == "i32":
                return (Type.Scalar(Scalar.I32), 0)
            if name == "u32":
                return (Type.Scalar(Scalar.U32), 0)
            if name == "f32":
                return (Type.Scalar(Scalar.F32), 0)
            if name == "f16":
                return (Type.Scalar(Scalar.F16), 0)
            if name == "vec2f":
                return (Type.Vec(2, Scalar.F32), 0)
            if name == "vec3f":
                return (Type.Vec(3, Scalar.F32), 0)
            if name == "vec4f":
                return (Type.Vec(4, Scalar.F32), 0)
            if name == "vec2u":
                return (Type.Vec(2, Scalar.U32), 0)
            if name == "vec3u":
                return (Type.Vec(3, Scalar.U32), 0)
            if name == "vec4u":
                return (Type.Vec(4, Scalar.U32), 0)
            if name == "vec2i":
                return (Type.Vec(2, Scalar.I32), 0)
            if name == "vec3i":
                return (Type.Vec(3, Scalar.I32), 0)
            if name == "vec4i":
                return (Type.Vec(4, Scalar.I32), 0)
            if name == "vec2h":
                return (Type.Vec(2, Scalar.F16), 0)
            if name == "vec3h":
                return (Type.Vec(3, Scalar.F16), 0)
            if name == "vec4h":
                return (Type.Vec(4, Scalar.F16), 0)
            if name == "sampler":
                return (Type.Sampler(), 0)
            if name == "sampler_comparison":
                return (Type.SamplerComparison(), 0)
            if (
                name == "texture_depth_2d"
                or name == "texture_depth_2d_array"
                or name == "texture_depth_cube"
                or name == "texture_depth_cube_array"
                or name == "texture_depth_multisampled_2d"
            ):
                return (Type.TextureDepth2d(), 0)
            if name == "texture_external":
                return (Type.TextureExternal(), 0)
            var alias_mat = parse_mat_alias(name)
            if alias_mat:
                var m = alias_mat.value()
                return (Type.Mat(m[0], m[1], m[2]), 0)
            raise WgslError.at(span, "unknown WGSL type '" + name + "'")
        case TypeExpr.Template(name, args):
            if name == "vec2" or name == "vec3" or name == "vec4":
                var n = UInt8(Int(name.as_bytes()[3]) - ord("0"))
                var s = resolve_scalar_arg(ctx, name, args, span, depth)
                return (Type.Vec(n, s), 0)
            var dims = parse_mat_dims(name)
            if dims:
                var d = dims.value()
                var s2 = resolve_scalar_arg(ctx, name, args, span, depth)
                if not (s2 == Scalar.F32 or s2 == Scalar.F16):
                    raise WgslError.at(span, "matrix element type must be floating-point, got " + scalar_str(s2))
                return (Type.Mat(d[0], d[1], s2), 0)
            if name == "atomic":
                var s3 = resolve_scalar_arg(ctx, name, args, span, depth)
                if s3 == Scalar.I32 or s3 == Scalar.U32:
                    return (Type.Atomic(s3), 0)
                raise WgslError.at(span, "atomic<> requires i32 or u32, got " + scalar_str(s3))
            if name == "array":
                return _resolve_array(ctx, args, span, in_uniform, depth)
            if name == "texture_2d" or name == "texture_multisampled_2d":
                return (Type.Texture2d(resolve_sampled_scalar(ctx, name, args, span, depth)), 0)
            if name == "texture_3d":
                return (Type.Texture3d(resolve_sampled_scalar(ctx, name, args, span, depth)), 0)
            if name == "texture_2d_array":
                return (Type.Texture2dArray(resolve_sampled_scalar(ctx, name, args, span, depth)), 0)
            if name == "texture_cube" or name == "texture_cube_array":
                return (Type.TextureCube(resolve_sampled_scalar(ctx, name, args, span, depth)), 0)
            if name == "texture_storage_2d" or name == "texture_storage_2d_array" or name == "texture_storage_3d":
                return resolve_storage_texture(name, args, span)
            if name == "ptr":
                return resolve_ptr_type(ctx, args, span, depth)
            raise WgslError.at(span, "unknown template type '" + name + "'")


def _resolve_array(
    ctx: CheckCtx, args: List[TemplateArg], span: Span, in_uniform: Bool, depth: Int
) raises WgslError -> Tuple[Type, Int]:
    if len(args) > 2:
        raise WgslError.at(span, "array<> expects 1 or 2 template arguments, got " + String(len(args)))
    if len(args) == 0:
        raise WgslError.at(span, "array<> requires element type")
    var elem_te: TypeExpr
    match args[0]:
        case TemplateArg.TypeArg(te):
            elem_te = te.copy()
        case _:
            raise WgslError.at(span, "array<> requires element type")
    var er = resolve_type_at_depth(ctx, elem_te, span, in_uniform, depth + 1)
    var elem = er[0]
    var elem_depth = er[1]
    if contains_runtime_sized_array(ctx.structs, elem):
        raise WgslError.at(span, "array element type cannot contain a runtime-sized array")
    var ea = size_and_align_for(ctx, elem, in_uniform)
    var esize = ea[0]
    var ealign = ea[1]
    var raw_stride = checked_round_up(esize, ealign)
    var stride = raw_stride
    if in_uniform:
        stride = checked_round_up(raw_stride, 16)
    var len_opt: Optional[UInt32] = None
    if len(args) == 2:
        match args[1]:
            case TemplateArg.ExprArg(e):
                var v = const_as_u32(eval_const_in(ctx.consts, e, None, Span(), 0))
                if not v or v.value() == 0:
                    raise WgslError.at(span, "array length must be a positive integer")
                len_opt = v.value()
            case TemplateArg.TypeArg(te):
                match te:
                    case TypeExpr.Named(c):
                        var cv = ctx.consts.get(c)
                        var cu = Optional[UInt32](None)
                        if cv:
                            cu = const_as_u32(cv.value())
                        if not cu or cu.value() == 0:
                            raise WgslError.at(
                                span, "array length const '" + c + "' must be a positive integer"
                            )
                        len_opt = cu.value()
                    case _:
                        raise WgslError.at(span, "array length must be a positive integer")
    if len_opt:
        var prod = UInt64(stride) * UInt64(len_opt.value())
        if prod > 4294967295:
            raise WgslError.at(span, "array byte size overflowed u32")
    return (Type.Array(ArcPointer(elem), len_opt, stride), elem_depth + 1)


def resolve_ptr_type(
    ctx: CheckCtx, args: List[TemplateArg], span: Span, depth: Int
) raises WgslError -> Tuple[Type, Int]:
    if not (len(args) == 2 or len(args) == 3):
        raise WgslError.at(span, "ptr expects 2 or 3 template arguments")
    var space: AddressSpace
    match args[0]:
        case TemplateArg.TypeArg(TypeExpr.Named(s)):
            if s == "function":
                space = AddressSpace.Function
            elif s == "private":
                space = AddressSpace.Private
            elif s == "workgroup":
                space = AddressSpace.Workgroup
            elif s == "uniform":
                space = AddressSpace.Uniform
            elif s == "storage":
                space = AddressSpace.Storage
            else:
                raise WgslError.at(span, "invalid ptr address space '" + s + "'")
        case _:
            raise WgslError.at(span, "ptr requires an address space")
    # 0 = absent, 1 = read, 2 = read_write
    var explicit = 0
    if len(args) > 2:
        match args[2]:
            case TemplateArg.TypeArg(TypeExpr.Named(a)):
                if a == "read":
                    explicit = 1
                elif a == "read_write":
                    explicit = 2
                else:
                    raise WgslError.at(span, "invalid ptr access mode")
            case _:
                raise WgslError.at(span, "invalid ptr access mode")
    var access: AccessMode
    var is_fwrite = space == AddressSpace.Function or space == AddressSpace.Private or space == AddressSpace.Workgroup
    if (is_fwrite and (explicit == 0 or explicit == 2)) or (space == AddressSpace.Storage and explicit == 2):
        access = AccessMode.ReadWrite
    elif (space == AddressSpace.Uniform or space == AddressSpace.Storage) and (explicit == 0 or explicit == 1):
        access = AccessMode.Read
    else:
        raise WgslError.at(span, "invalid ptr access mode for address space")
    var pointee: TypeExpr
    match args[1]:
        case TemplateArg.TypeArg(t):
            pointee = t.copy()
        case _:
            raise WgslError.at(span, "ptr requires a pointee type")
    var r = resolve_type_at_depth(ctx, pointee, span, space == AddressSpace.Uniform, depth + 1)
    var inner = r[0]
    match inner:
        case Type.Ptr(_, _, _):
            raise WgslError.at(span, "pointer-to-pointer types are not allowed")
        case _:
            pass
    return (Type.Ptr(space, ArcPointer(inner), access), r[1] + 1)


def check_member_ty(ctx: CheckCtx, base_ty: Type, field: String, span: Span) raises WgslError -> Type:
    var cur = base_ty
    while True:
        var nxt: Optional[Type] = None
        match cur:
            case Type.Ptr(_, inner, _):
                nxt = inner[]
            case _:
                pass
        if not nxt:
            break
        cur = nxt.value()
    match cur:
        case Type.Struct(sn):
            var elem: Optional[Scalar] = None
            if sn == "__atomic_compare_exchange_result<u32>":
                elem = Scalar.U32
            elif sn == "__atomic_compare_exchange_result<i32>":
                elem = Scalar.I32
            if elem:
                if field == "old_value":
                    return Type.Scalar(elem.value())
                if field == "exchanged":
                    return Type.Scalar(Scalar.Bool)
                raise WgslError.at(span, "unknown field '" + field + "' on struct '" + sn + "'")
            var sl = ctx.structs.get(sn)
            if not sl:
                raise WgslError.at(span, "unknown struct '" + sn + "'")
            for f in sl.value().fields:
                if f.name == field:
                    return f.ty
            raise WgslError.at(span, "unknown field '" + field + "' on struct '" + sn + "'")
        case Type.Vec(vec_len, s):
            var n = len(field.as_bytes())
            var valid_xyzw = True
            var valid_rgba = True
            for c in field.as_bytes():
                if not (c == UInt8(ord("x")) or c == UInt8(ord("y")) or c == UInt8(ord("z")) or c == UInt8(ord("w"))):
                    valid_xyzw = False
                if not (c == UInt8(ord("r")) or c == UInt8(ord("g")) or c == UInt8(ord("b")) or c == UInt8(ord("a"))):
                    valid_rgba = False
            if n == 0 or n > 4 or (not valid_xyzw and not valid_rgba):
                raise WgslError.at(span, "invalid vector swizzle '." + field + "'")
            for c in field.as_bytes():
                var idx: UInt8 = 3
                if c == UInt8(ord("x")) or c == UInt8(ord("r")):
                    idx = 0
                elif c == UInt8(ord("y")) or c == UInt8(ord("g")):
                    idx = 1
                elif c == UInt8(ord("z")) or c == UInt8(ord("b")):
                    idx = 2
                if idx >= vec_len:
                    raise WgslError.at(
                        span,
                        "swizzle '." + field + "' component out of range for vec" + String(vec_len),
                    )
            if n == 1:
                return Type.Scalar(s)
            return Type.Vec(UInt8(n), s)
        case _:
            raise WgslError.at(span, "cannot access member '." + field + "' on " + debug_type(cur))


def index_result_ty(bt: Type) -> Type:
    var inner = bt
    match bt:
        case Type.Ptr(_, i, _):
            inner = i[]
        case _:
            pass
    match inner:
        case Type.Array(elem, _, _):
            return elem[]
        case Type.Vec(_, s):
            return Type.Scalar(s)
        case Type.Mat(_, r, s):
            return Type.Vec(r, s)
        case _:
            return Type.Scalar(Scalar.F32)


def apply_uniform_array_stride(ctx: CheckCtx, ty: Type) raises WgslError -> Type:
    """Rewrites array strides to the uniform-buffer rule (each level rounded to 16)."""
    var dims = List[Optional[UInt32]]()
    var cur = ty
    while True:
        var nxt: Optional[Type] = None
        var dim: Optional[UInt32] = None
        match cur:
            case Type.Array(elem, l, _):
                nxt = elem[]
                dim = l
            case _:
                pass
        if not nxt:
            break
        dims.append(dim)
        cur = nxt.value()
    if len(dims) == 0:
        return cur
    var sa = size_and_align_for(ctx, cur, True)
    var cur_size = sa[0]
    var cur_align = sa[1]
    var i = len(dims) - 1
    while i >= 0:
        var raw_stride = checked_round_up(cur_size, cur_align)
        var stride = checked_round_up(raw_stride, 16)
        var len_i = dims[i]
        if len_i:
            var prod = UInt64(stride) * UInt64(len_i.value())
            if prod > 4294967295:
                raise WgslError.msg("array byte size overflowed u32")
            cur_size = UInt32(prod)
        else:
            cur_size = stride
        cur = Type.Array(ArcPointer(cur), len_i, stride)
        i -= 1
    return cur


def assign_to_bin(op: AssignOp) -> BinOp:
    if op == AssignOp.Add:
        return BinOp.Add
    if op == AssignOp.Sub:
        return BinOp.Sub
    if op == AssignOp.Mul:
        return BinOp.Mul
    if op == AssignOp.Div:
        return BinOp.Div
    if op == AssignOp.Mod:
        return BinOp.Mod
    if op == AssignOp.BitAnd:
        return BinOp.BitAnd
    if op == AssignOp.BitOr:
        return BinOp.BitOr
    if op == AssignOp.BitXor:
        return BinOp.BitXor
    if op == AssignOp.Shl:
        return BinOp.Shl
    return BinOp.Shr


union RefItem(Copyable):
    """Work item for identifier collection (upstream RefItem)."""

    case E(Expr)
    case T(TypeExpr)
    case I(String)


def _push_template_args(args: List[TemplateArg], mut stack: List[RefItem]):
    var i = len(args) - 1
    while i >= 0:
        match args[i]:
            case TemplateArg.TypeArg(te):
                stack.append(RefItem.T(te.copy()))
            case TemplateArg.ExprArg(e):
                stack.append(RefItem.E(e.copy()))
        i -= 1


def _drain_ref_items(mut stack: List[RefItem], mut out: List[String]):
    while len(stack) > 0:
        var item = stack.pop()
        match item:
            case RefItem.I(n):
                out.append(n)
            case RefItem.T(te):
                match te:
                    case TypeExpr.Named(n):
                        out.append(n)
                    case TypeExpr.Template(_, args):
                        _push_template_args(args, stack)
            case RefItem.E(expr):
                match expr:
                    case Expr.Ident(n):
                        out.append(n)
                    case Expr.Unary(_, inner):
                        stack.append(RefItem.E(inner[].copy()))
                    case Expr.Member(base, _):
                        stack.append(RefItem.E(base[].copy()))
                    case Expr.Binary(_, left, right):
                        stack.append(RefItem.E(right[].copy()))
                        stack.append(RefItem.E(left[].copy()))
                    case Expr.Index(base, index):
                        stack.append(RefItem.E(index[].copy()))
                        stack.append(RefItem.E(base[].copy()))
                    case Expr.Call(callee, targs, args):
                        var i = len(args) - 1
                        while i >= 0:
                            stack.append(RefItem.E(args[i].copy()))
                            i -= 1
                        _push_template_args(targs, stack)
                        stack.append(RefItem.I(callee))
                    case _:
                        pass


def collect_type_idents(te: TypeExpr, mut out: List[String]):
    var stack = List[RefItem]()
    stack.append(RefItem.T(te.copy()))
    _drain_ref_items(stack, out)


def collect_expr_idents(expr: Expr, mut out: List[String]):
    var stack = List[RefItem]()
    stack.append(RefItem.E(expr.copy()))
    _drain_ref_items(stack, out)


def detect_const_cycles(consts: List[ConstDecl]) raises WgslError:
    var map = Dict[String, Int]()
    for i in range(len(consts)):
        var c = consts[i].copy()
        if c.name in map:
            raise WgslError.at(c.span, "duplicate const '" + c.name + "'")
        map[c.name] = i
    var n = len(consts)
    var state = List[Int]()
    for _ in range(n):
        state.append(0)
    var stack = List[Tuple[Int, Bool]]()
    for start in range(n):
        if state[start] != 0:
            continue
        stack.append((start, False))
        while len(stack) > 0:
            var top = stack.pop()
            var idx = top[0]
            var done = top[1]
            if done:
                state[idx] = 2
                continue
            if state[idx] != 0:
                continue
            state[idx] = 1
            stack.append((idx, True))
            var refs = List[String]()
            var cdecl = consts[idx].copy()
            if cdecl.ty:
                collect_type_idents(cdecl.ty.value(), refs)
            collect_expr_idents(cdecl.init, refs)
            var r = len(refs) - 1
            while r >= 0:
                var dep = map.get(refs[r])
                if dep:
                    var d = dep.value()
                    if state[d] == 1:
                        raise WgslError.at(
                            cdecl.span, "cyclic constant declaration involving '" + cdecl.name + "'"
                        )
                    if state[d] == 0:
                        stack.append((d, False))
                r -= 1


union CallItem(Copyable):
    """Work item for call collection (upstream CallItem)."""

    case S(Stmt)
    case E(Expr)


def _push_stmts_rev(stmts: List[Stmt], mut stack: List[CallItem]):
    var i = len(stmts) - 1
    while i >= 0:
        stack.append(CallItem.S(stmts[i].copy()))
        i -= 1


def _push_exprs_rev(exprs: List[Expr], mut stack: List[CallItem]):
    var i = len(exprs) - 1
    while i >= 0:
        stack.append(CallItem.E(exprs[i].copy()))
        i -= 1


def collect_calls_in_stmts(stmts: List[Stmt], mut out: List[String]):
    """Callee names in visit order (upstream collect_calls_in_stmts)."""
    var stack = List[CallItem]()
    _push_stmts_rev(stmts, stack)
    while len(stack) > 0:
        var item = stack.pop()
        match item:
            case CallItem.S(stmt):
                _visit_stmt(stmt, stack)
            case CallItem.E(expr):
                match expr:
                    case Expr.Unary(_, inner):
                        stack.append(CallItem.E(inner[].copy()))
                    case Expr.Member(base, _):
                        stack.append(CallItem.E(base[].copy()))
                    case Expr.Binary(_, left, right):
                        stack.append(CallItem.E(right[].copy()))
                        stack.append(CallItem.E(left[].copy()))
                    case Expr.Index(base, index):
                        stack.append(CallItem.E(index[].copy()))
                        stack.append(CallItem.E(base[].copy()))
                    case Expr.Call(callee, _, args):
                        out.append(callee)
                        _push_exprs_rev(args, stack)
                    case _:
                        pass


def _visit_stmt(stmt: Stmt, mut stack: List[CallItem]):
    match stmt:
        case Stmt.Block(body):
            _push_stmts_rev(body, stack)
        case Stmt.Let(_, _, init, _):
            stack.append(CallItem.E(init.copy()))
        case Stmt.Const(_, _, init, _):
            stack.append(CallItem.E(init.copy()))
        case Stmt.PhonyAssign(rhs, _):
            stack.append(CallItem.E(rhs.copy()))
        case Stmt.ExprStmt(e):
            stack.append(CallItem.E(e.copy()))
        case Stmt.IncrDecr(lhs, _, _):
            stack.append(CallItem.E(lhs.copy()))
        case Stmt.Var(_, _, init, _):
            if init:
                stack.append(CallItem.E(init.value().copy()))
        case Stmt.Return(value, _):
            if value:
                stack.append(CallItem.E(value.value().copy()))
        case Stmt.Assign(lhs, _, rhs, _):
            stack.append(CallItem.E(rhs.copy()))
            stack.append(CallItem.E(lhs.copy()))
        case Stmt.If(cond, then_body, else_body, _):
            if else_body:
                _push_stmts_rev(else_body.value(), stack)
            _push_stmts_rev(then_body, stack)
            stack.append(CallItem.E(cond.copy()))
        case Stmt.For(init, cond, update, body, _):
            _push_stmts_rev(body, stack)
            if update:
                stack.append(CallItem.S(update.value()[].copy()))
            if cond:
                stack.append(CallItem.E(cond.value().copy()))
            if init:
                stack.append(CallItem.S(init.value()[].copy()))
        case Stmt.While(cond, body, _):
            _push_stmts_rev(body, stack)
            stack.append(CallItem.E(cond.copy()))
        case Stmt.Loop(body, continuing, _):
            if continuing:
                _push_stmts_rev(continuing.value(), stack)
            _push_stmts_rev(body, stack)
        case Stmt.Switch(selector, cases, _):
            var i = len(cases) - 1
            while i >= 0:
                _push_stmts_rev(cases[i].body, stack)
                _push_exprs_rev(cases[i].selectors, stack)
                i -= 1
            stack.append(CallItem.E(selector.copy()))
        case _:
            pass


def validate_call_graph(functions: List[FnDecl]) raises WgslError:
    var by_name = Dict[String, Int]()
    for i in range(len(functions)):
        by_name[functions[i].name] = i
    var state = List[Int]()
    for _ in range(len(functions)):
        state.append(0)
    var calls_arena: List[String]
    var stack = List[Tuple[Int, Int, Int]]()
    for si in range(len(functions)):
        var start_idx = by_name.get(functions[si].name).value()
        if state[start_idx] != 0:
            continue
        state[start_idx] = 1
        calls_arena = List[String]()
        collect_calls_in_stmts(functions[start_idx].body, calls_arena)
        stack.append((start_idx, 0, 0))
        while len(stack) > 0:
            var top = len(stack) - 1
            var caller_idx = stack[top][0]
            var arena_start = stack[top][1]
            var next_idx = stack[top][2]
            if next_idx >= len(calls_arena):
                state[caller_idx] = 2
                while len(calls_arena) > arena_start:
                    _ = calls_arena.pop()
                _ = stack.pop()
                continue
            var callee = calls_arena[next_idx]
            stack[top] = (caller_idx, arena_start, next_idx + 1)
            var tgt = by_name.get(callee)
            if not tgt:
                continue
            var target_idx = tgt.value()
            var caller_decl = functions[caller_idx].copy()
            var caller = caller_decl.name
            if is_entry_point_fn(functions[target_idx]):
                raise WgslError.at(caller_decl.span, "cannot call entry point '" + callee + "' from '" + caller + "'")
            if state[target_idx] == 1:
                raise WgslError.at(caller_decl.span, "recursive function call involving '" + caller + "'")
            if state[target_idx] == 0:
                state[target_idx] = 1
                var child_start = len(calls_arena)
                collect_calls_in_stmts(functions[target_idx].body, calls_arena)
                stack.append((target_idx, child_start, child_start))


def validate_mat_ctor_args(
    c: UInt8,
    r: UInt8,
    s: Scalar,
    args: List[Expr],
    arg_tys: List[Type],
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError:
    if len(args) == 0:
        return
    if len(args) == 1:
        match arg_tys[0]:
            case Type.Mat(ac, ar, fs):
                if (fs == Scalar.F32 or fs == Scalar.F16) and ac == c and ar == r:
                    return
            case _:
                pass
        raise WgslError.at(
            span,
            "mat" + String(c) + "x" + String(r) + " single-argument constructor requires mat"
            + String(c) + "x" + String(r) + "<f32|f16>, got " + debug_type(arg_tys[0]),
        )
    var cols = Int(c)
    var total = cols * Int(r)
    if len(args) == cols:
        var col_ty = Type.Vec(r, s)
        for idx in range(len(args)):
            var got = arg_tys[idx]
            var explicit_int_vec = False
            match got:
                case Type.Vec(_, gs):
                    explicit_int_vec = gs == Scalar.I32 and not is_abstract_int_vec_expr_in(consts, args[idx])
                case _:
                    pass
            if explicit_int_vec or not types_compatible_with_expr_in(col_ty, got, args[idx], consts):
                raise WgslError.at(
                    span,
                    "mat" + String(c) + "x" + String(r) + " column " + String(idx + 1) + " mismatch: expected "
                    + debug_type(col_ty) + ", got " + debug_type(got),
                )
        return
    if len(args) == total:
        var scalar_ty = Type.Scalar(s)
        for idx in range(len(args)):
            if not types_compatible_with_expr_in(scalar_ty, arg_tys[idx], args[idx], consts):
                raise WgslError.at(
                    span,
                    "mat" + String(c) + "x" + String(r) + " component " + String(idx + 1) + " mismatch: expected "
                    + debug_type(scalar_ty) + ", got " + debug_type(arg_tys[idx]),
                )
        return
    raise WgslError.at(
        span,
        "mat" + String(c) + "x" + String(r) + " constructor expects 0, 1, " + String(cols) + ", or "
        + String(total) + " arguments, got " + String(len(args)),
    )


def _scalar_compat_for_mat(mat_s: Scalar, sc_s: Scalar, expr: Expr, consts: Dict[String, ConstValue]) raises WgslError -> Bool:
    if mat_s == sc_s:
        return True
    if sc_s == Scalar.I32 and is_abstract_int_expr_in(consts, expr):
        return True
    return mat_s == Scalar.F16 and sc_s == Scalar.F32 and is_abstract_float_expr_in(consts, expr)


def check_matrix_binary(
    op: BinOp,
    lt: Type,
    rt: Type,
    left: Expr,
    right: Expr,
    consts: Dict[String, ConstValue],
    span: Span,
) raises WgslError -> Optional[Type]:
    """Matrix operator typing. Returns None when neither operand is a matrix (upstream None)."""
    match lt:
        case Type.Mat(k1, r, s1):
            match rt:
                case Type.Mat(c, k2, s2):
                    if s1 != s2:
                        raise WgslError.at(
                            span, "matrix scalar type mismatch: " + scalar_str(s1) + " and " + scalar_str(s2)
                        )
                    if op == BinOp.Mul and k1 == k2:
                        return Type.Mat(c, r, s1)
                    if (op == BinOp.Add or op == BinOp.Sub) and k1 == c and r == k2:
                        return Type.Mat(c, r, s1)
                    raise WgslError.at(
                        span,
                        "matrix " + binop_str(op) + " dimension mismatch: mat" + String(k1) + "x" + String(r)
                        + " and mat" + String(c) + "x" + String(k2),
                    )
                case Type.Vec(n, s2):
                    if op != BinOp.Mul or k1 != n:
                        raise WgslError.at(
                            span,
                            "matrix-vector " + binop_str(op) + " mismatch: mat" + String(k1) + "x" + String(r)
                            + " and vec" + String(n),
                        )
                    if s1 != s2:
                        raise WgslError.at(
                            span,
                            "matrix-vector scalar mismatch: mat" + String(k1) + "x" + String(r) + "<"
                            + scalar_str(s1) + "> and vec" + String(n) + "<" + scalar_str(s2) + ">",
                        )
                    return Type.Vec(r, s1)
                case Type.Scalar(s2):
                    if op != BinOp.Mul:
                        raise WgslError.at(span, "unsupported matrix-scalar operator " + binop_str(op))
                    if not _scalar_compat_for_mat(s1, s2, right, consts):
                        raise WgslError.at(
                            span,
                            "matrix-scalar type mismatch: mat" + String(k1) + "x" + String(r) + "<"
                            + scalar_str(s1) + "> and " + scalar_str(s2),
                        )
                    return Type.Mat(k1, r, s1)
                case _:
                    return None
        case Type.Vec(n, s1):
            match rt:
                case Type.Mat(c, rr, s2):
                    if op != BinOp.Mul or n != rr:
                        raise WgslError.at(
                            span,
                            "vector-matrix " + binop_str(op) + " mismatch: vec" + String(n) + " and mat"
                            + String(c) + "x" + String(rr),
                        )
                    if s1 != s2:
                        raise WgslError.at(
                            span,
                            "vector-matrix scalar mismatch: vec" + String(n) + "<" + scalar_str(s1)
                            + "> and mat" + String(c) + "x" + String(rr) + "<" + scalar_str(s2) + ">",
                        )
                    return Type.Vec(c, s2)
                case _:
                    return None
        case Type.Scalar(s1):
            match rt:
                case Type.Mat(c, r, s2):
                    if op != BinOp.Mul:
                        raise WgslError.at(span, "unsupported matrix-scalar operator " + binop_str(op))
                    if not _scalar_compat_for_mat(s2, s1, left, consts):
                        raise WgslError.at(
                            span,
                            "scalar-matrix type mismatch: " + scalar_str(s1) + " and mat" + String(c) + "x"
                            + String(r) + "<" + scalar_str(s2) + ">",
                        )
                    return Type.Mat(c, r, s2)
                case _:
                    return None
        case _:
            return None
