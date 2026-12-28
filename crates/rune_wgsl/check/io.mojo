# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/io.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validation and reflection helpers for WGSL `@builtin`, `@interpolate`, `@invariant`, and
entry-point I/O.

The InterpolationType, InterpolationSampling and EntryPointIo records live in
shared_types_103_3.mojo (they are used by the layout records there) and are re-exported
through this module's imports."""

from std.collections import Dict
from std.memory import ArcPointer

from rune_wgsl.ast import AccessMode, AttrArg, Attribute, Expr, FnDecl, Module, TemplateArg, TypeExpr, is_entry_point_fn
from rune_wgsl.check.eval import eval_const_in
from rune_wgsl.check.shared_types_103_3 import (
    CheckCtx,
    ConstValue,
    EntryPointInfo,
    EntryPointIo,
    FieldBinding,
    GlobalBindingInfo,
    InterpolationSampling,
    InterpolationType,
    Scalar,
    StructLayout,
    Type,
    const_as_u32,
)
from rune_wgsl.lexer import Span, WgslError
from rune_wgsl.lib import WgslStage


@fieldwise_init
struct IoAttrs(Copyable, Movable):
    """Validated `@interpolate` and `@invariant` attributes on a shader I/O item."""

    var interpolation: Optional[InterpolationType]
    var sampling: Optional[InterpolationSampling]
    var invariant: Bool


def attr_u32(ctx: CheckCtx, attrs: List[Attribute], name: String) raises WgslError -> Optional[UInt32]:
    """Evaluates the first argument of the first attribute called `name` as a u32 constant."""
    for a in attrs:
        if a.name == name and len(a.args) > 0:
            match a.args[0]:
                case AttrArg.ExprArg(e):
                    var v = eval_const_in(ctx.consts, e, None, Span(), 0)
                    var u = const_as_u32(v)
                    if not u:
                        raise WgslError.at(a.span, "@" + name + " argument must be a u32 constant")
                    return u
                case _:
                    pass
    return None


def is_integer_io_type(ty: Type) -> Bool:
    match ty:
        case Type.Scalar(s):
            return s == Scalar.I32 or s == Scalar.U32
        case Type.Vec(_, s):
            return s == Scalar.I32 or s == Scalar.U32
        case _:
            return False


def _is_float_io_type(ty: Type) -> Bool:
    match ty:
        case Type.Scalar(s):
            return s == Scalar.F32 or s == Scalar.F16
        case Type.Vec(_, s):
            return s == Scalar.F32 or s == Scalar.F16
        case _:
            return False


def _attr_arg_ident(arg: AttrArg) -> Optional[String]:
    match arg:
        case AttrArg.IdentArg(s):
            return s
        case AttrArg.ExprArg(e):
            match e:
                case Expr.Ident(s2):
                    return s2
                case _:
                    return None


def _parse_interpolation_type(raw: String, span: Span) raises WgslError -> InterpolationType:
    if raw == "flat":
        return InterpolationType.Flat
    if raw == "perspective":
        return InterpolationType.Perspective
    if raw == "linear":
        return InterpolationType.Linear
    raise WgslError.at(span, "unknown @interpolate type '" + raw + "'")


def _parse_interpolation_sampling(raw: String, span: Span) raises WgslError -> InterpolationSampling:
    if raw == "center":
        return InterpolationSampling.Center
    if raw == "centroid":
        return InterpolationSampling.Centroid
    if raw == "sample":
        return InterpolationSampling.Sample
    if raw == "first":
        return InterpolationSampling.First
    if raw == "either":
        return InterpolationSampling.Either
    raise WgslError.at(span, "unknown @interpolate sampling '" + raw + "'")


def _validate_interpolation_pair(
    kind: InterpolationType, sampling: Optional[InterpolationSampling], span: Span
) raises WgslError:
    if kind == InterpolationType.Flat:
        if not sampling:
            return
        var s = sampling.value()
        if s == InterpolationSampling.First or s == InterpolationSampling.Either:
            return
        raise WgslError.at(span, "@interpolate(flat, ...) only allows 'first' or 'either' sampling")
    # perspective or linear
    if not sampling:
        return
    var s2 = sampling.value()
    if s2 == InterpolationSampling.Center or s2 == InterpolationSampling.Centroid or s2 == InterpolationSampling.Sample:
        return
    raise WgslError.at(
        span,
        "@interpolate(perspective|linear, ...) only allows 'center', 'centroid', or 'sample' sampling",
    )


def parse_io_attrs(attrs: List[Attribute], binding: Optional[FieldBinding], ty: Type) raises WgslError -> IoAttrs:
    """Parses and validates `@interpolate(...)` and `@invariant` against `binding` and `ty`."""
    var out = IoAttrs(None, None, False)
    var interp_span: Optional[Span] = None
    var inv_span: Optional[Span] = None
    for attr in attrs:
        if attr.name == "interpolate":
            if interp_span:
                raise WgslError.at(attr.span, "duplicate @interpolate attribute")
            interp_span = attr.span
            if len(attr.args) == 0:
                raise WgslError.at(attr.span, "@interpolate requires 1 or 2 arguments")
            if len(attr.args) > 2:
                raise WgslError.at(attr.span, "@interpolate accepts at most 2 arguments")
            var kind_str = _attr_arg_ident(attr.args[0])
            if not kind_str:
                raise WgslError.at(attr.span, "@interpolate type must be an identifier")
            var kind = _parse_interpolation_type(kind_str.value(), attr.span)
            var sampling: Optional[InterpolationSampling] = None
            if len(attr.args) > 1:
                var s_str = _attr_arg_ident(attr.args[1])
                if not s_str:
                    raise WgslError.at(attr.span, "@interpolate sampling must be an identifier")
                sampling = _parse_interpolation_sampling(s_str.value(), attr.span)
            _validate_interpolation_pair(kind, sampling, attr.span)
            out.interpolation = kind
            out.sampling = sampling
        elif attr.name == "invariant":
            if inv_span:
                raise WgslError.at(attr.span, "duplicate @invariant attribute")
            if len(attr.args) > 0:
                raise WgslError.at(attr.span, "@invariant takes no arguments")
            inv_span = attr.span
            out.invariant = True
    if interp_span and out.interpolation:
        var ispan = interp_span.value()
        var kind2 = out.interpolation.value()
        if not field_binding_is_location(binding):
            raise WgslError.at(ispan, "@interpolate requires a @location attribute")
        if is_integer_io_type(ty) and kind2 != InterpolationType.Flat:
            raise WgslError.at(ispan, "integer user-defined I/O only supports @interpolate(flat)")
        if not is_integer_io_type(ty) and not _is_float_io_type(ty):
            raise WgslError.at(ispan, "@interpolate is only valid on numeric scalar or vector types")
    if inv_span:
        var vspan = inv_span.value()
        var is_position = False
        if binding:
            match binding.value():
                case FieldBinding.Builtin(b):
                    is_position = b == "position"
                case _:
                    pass
        if not is_position:
            raise WgslError.at(vspan, "@invariant is only valid on @builtin(position)")
        var is_vec4f = False
        match ty:
            case Type.Vec(n, s):
                is_vec4f = n == 4 and s == Scalar.F32
            case _:
                pass
        if not is_vec4f:
            raise WgslError.at(vspan, "@invariant @builtin(position) requires type vec4<f32>")
    return out^


def field_binding_is_location(b: Optional[FieldBinding]) -> Bool:
    if not b:
        return False
    match b.value():
        case FieldBinding.Location(_, _):
            return True
        case _:
            return False


def _validate_builtin_name(name: String, span: Span) raises WgslError:
    if (
        name == "vertex_index"
        or name == "instance_index"
        or name == "position"
        or name == "front_facing"
        or name == "frag_depth"
        or name == "sample_index"
        or name == "sample_mask"
        or name == "local_invocation_id"
        or name == "local_invocation_index"
        or name == "global_invocation_id"
        or name == "workgroup_id"
        or name == "num_workgroups"
    ):
        return
    if (
        name == "subgroup_size"
        or name == "subgroup_invocation_id"
        or name == "subgroup_id"
        or name == "num_subgroups"
    ):
        raise WgslError.at(
            span,
            "unsupported @builtin value '" + name + "': subgroup built-ins are not yet implemented in `rune-wgsl`",
        )
    raise WgslError.at(span, "unknown @builtin value '" + name + "'")


def parse_builtin_attr(attrs: List[Attribute]) raises WgslError -> Optional[Tuple[String, Span]]:
    var found: Optional[Tuple[String, Span]] = None
    for attr in attrs:
        if attr.name != "builtin":
            continue
        if found:
            raise WgslError.at(attr.span, "duplicate @builtin attribute")
        if len(attr.args) != 1:
            raise WgslError.at(attr.span, "@builtin requires exactly 1 argument")
        match attr.args[0]:
            case AttrArg.IdentArg(name):
                _validate_builtin_name(name, attr.span)
                found = (name, attr.span)
            case _:
                raise WgslError.at(attr.span, "@builtin argument must be an identifier")
    return found


def _has_location_attr(attrs: List[Attribute]) -> Bool:
    for a in attrs:
        if a.name == "location":
            return True
    return False


def _reject_location_builtin_conflict(attrs: List[Attribute], span: Span) raises WgslError:
    if _has_location_attr(attrs):
        raise WgslError.at(span, "cannot combine @location and @builtin attributes")


def _validate_helper_builtin_attrs(attrs: List[Attribute], span: Span) raises WgslError:
    var b = parse_builtin_attr(attrs)
    if not b:
        return
    _reject_location_builtin_conflict(attrs, span)
    raise WgslError.at(
        b.value()[1],
        "@builtin is only valid on entry-point parameters, return values, and struct fields",
    )


def validate_helper_builtins(f: FnDecl) raises WgslError:
    """Rejects direct `@builtin(...)` attributes on non-entry-point signatures."""
    for p in f.params:
        _validate_helper_builtin_attrs(p.attrs, p.span)
    _validate_helper_builtin_attrs(f.return_attrs, f.span)


def resolve_io_item(
    ctx: CheckCtx, attrs: List[Attribute], ty: Type, span: Span
) raises WgslError -> Tuple[Optional[FieldBinding], IoAttrs]:
    """Resolves `@location` / `@blend_src` / `@builtin` plus `@interpolate` / `@invariant` on an I/O item."""
    var blend_src = attr_u32(ctx, attrs, "blend_src")
    if blend_src and not ctx.dual_enabled:
        raise WgslError.at(span, "@blend_src requires `enable dual_source_blending;`")
    var location = attr_u32(ctx, attrs, "location")
    var builtin = parse_builtin_attr(attrs)
    var binding: Optional[FieldBinding] = None
    if builtin:
        _reject_location_builtin_conflict(attrs, span)
        binding = FieldBinding.Builtin(builtin.value()[0])
    elif location:
        binding = FieldBinding.Location(location.value(), blend_src)
    var io = parse_io_attrs(attrs, binding, ty)
    return (binding, io^)


def _push_locations(ctx: CheckCtx, binding: Optional[FieldBinding], ty: Type, mut out: List[UInt32]) raises WgslError:
    if binding:
        match binding.value():
            case FieldBinding.Location(loc, _):
                out.append(loc)
                return
            case _:
                pass
    match ty:
        case Type.Struct(sn):
            var sl = ctx.structs.get(sn)
            if sl:
                for field in sl.value().fields:
                    if field.binding:
                        match field.binding.value():
                            case FieldBinding.Location(loc2, _):
                                out.append(loc2)
                            case _:
                                pass
        case _:
            pass


def collect_entry_point(
    ctx: CheckCtx,
    f: FnDecl,
    stage: WgslStage,
    workgroup_size: List[UInt32],
    param_tys: List[Type],
    return_ty: Optional[Type],
) raises WgslError -> EntryPointInfo:
    """Reflects one entry point, including per-parameter and return I/O metadata (upstream collect_entry_point)."""
    var input_locations = List[UInt32]()
    var inputs = List[EntryPointIo]()
    for i in range(len(f.params)):
        var p = f.params[i].copy()
        var ty = param_tys[i]
        var bi = resolve_io_item(ctx, p.attrs, ty, p.span)
        var binding = bi[0]
        var io = bi[1].copy()
        _push_locations(ctx, binding, ty, input_locations)
        inputs.append(
            EntryPointIo(
                Optional[String](p.name),
                ty,
                binding,
                io.interpolation,
                io.sampling,
                io.invariant,
            )
        )
    var output_locations = List[UInt32]()
    var output: Optional[EntryPointIo] = None
    if return_ty:
        var rty = return_ty.value()
        var bo = resolve_io_item(ctx, f.return_attrs, rty, f.span)
        var obinding = bo[0]
        var oio = bo[1].copy()
        _push_locations(ctx, obinding, rty, output_locations)
        output = EntryPointIo(None, rty, obinding, oio.interpolation, oio.sampling, oio.invariant)
    else:
        _ = resolve_io_item(ctx, f.return_attrs, Type.Void(), f.span)
    return EntryPointInfo(f.name, stage, workgroup_size.copy(), input_locations^, output_locations^, inputs^, output^)


struct FnUsageCsr(Movable):
    """Flat CSR storage for per-function referenced globals and called user-function indices.

    Last-wins name-to-index map, as upstream."""

    var global_offsets: List[Int]
    var used_globals: List[Int]
    var callee_offsets: List[Int]
    var callees: List[Int]
    var fn_index: Dict[String, Int]

    def __init__(out self, functions: List[FnDecl]):
        self.fn_index = Dict[String, Int]()
        for idx in range(len(functions)):
            self.fn_index[functions[idx].name] = idx
        self.global_offsets = List[Int]()
        self.global_offsets.append(0)
        self.used_globals = List[Int]()
        self.callee_offsets = List[Int]()
        self.callee_offsets.append(0)
        self.callees = List[Int]()

    def push(mut self, used: List[Int], callees_in: List[Int]):
        """Appends referenced globals and resolved callee indices for the next function."""
        for g in used:
            self.used_globals.append(g)
        self.global_offsets.append(len(self.used_globals))
        for c in callees_in:
            self.callees.append(c)
        self.callee_offsets.append(len(self.callees))

    def fn_count(self) -> Int:
        return len(self.global_offsets) - 1

    def index_of(self, name: String) -> Optional[Int]:
        return self.fn_index.get(name)

    def globals_of(self, idx: Int) -> List[Int]:
        var out = List[Int]()
        for k in range(self.global_offsets[idx], self.global_offsets[idx + 1]):
            out.append(self.used_globals[k])
        return out^

    def callees_of(self, idx: Int) -> List[Int]:
        var out = List[Int]()
        for k in range(self.callee_offsets[idx], self.callee_offsets[idx + 1]):
            out.append(self.callees[k])
        return out^


def _mark_visited(mut visited: List[UInt64], idx: Int) -> Bool:
    """Marks bit `idx` and returns True when it flips from unset to set."""
    var word = idx >> 6
    var bit = UInt64(1) << UInt64(idx & 63)
    if (visited[word] & bit) != 0:
        return False
    visited[word] = visited[word] | bit
    return True


def validate_entry_point_bindings(ast: Module, globals: List[GlobalBindingInfo], fn_usage: FnUsageCsr) raises WgslError:
    """No entry point may reach two distinct globals with the same (@group, @binding)."""
    if len(globals) < 2:
        return
    var nwords = (fn_usage.fn_count() + 63) // 64
    for ep in ast.functions:
        if not is_entry_point_fn(ep):
            continue
        var start_opt = fn_usage.index_of(ep.name)
        if not start_opt:
            continue
        var visited = List[UInt64]()
        for _ in range(nwords):
            visited.append(0)
        var stack = List[Int]()
        var reachable = List[Bool]()
        for _ in range(len(globals)):
            reachable.append(False)
        var start = start_opt.value()
        if _mark_visited(visited, start):
            stack.append(start)
        while len(stack) > 0:
            var fn_idx = stack.pop()
            for g_idx in fn_usage.globals_of(fn_idx):
                reachable[g_idx] = True
            for callee in fn_usage.callees_of(fn_idx):
                if _mark_visited(visited, callee):
                    stack.append(callee)
        var seen = Dict[String, Int]()
        for g_idx in range(len(globals)):
            if not reachable[g_idx]:
                continue
            var g = globals[g_idx].copy()
            if g.group and g.binding:
                var gr = g.group.value()
                var bi = g.binding.value()
                var key = String(gr) + ":" + String(bi)
                var prev = seen.get(key)
                if prev:
                    var prev_idx = prev.value()
                    raise WgslError.at(
                        ast.globals[g_idx].span,
                        "duplicate @group(" + String(gr) + ") @binding(" + String(bi) + ") on '" + g.name
                        + "' (also used by '" + globals[prev_idx].name + "' in entry point '" + ep.name + "')",
                    )
                seen[key] = g_idx


def validate_entry_point_derivatives(
    ast: Module, fn_usage: FnUsageCsr, deriv_fns: Dict[String, Tuple[String, Span]]
) raises WgslError:
    """No @vertex/@compute entry point may statically reach a helper calling a fragment-only derivative."""
    if len(deriv_fns) == 0:
        return
    var nwords = (fn_usage.fn_count() + 63) // 64
    for ep in ast.functions:
        var stage = ""
        for a in ep.attrs:
            if a.name == "vertex":
                stage = "vertex"
                break
            if a.name == "compute":
                stage = "compute"
                break
        if stage == "":
            continue
        var start_opt = fn_usage.index_of(ep.name)
        if not start_opt:
            continue
        var visited = List[UInt64]()
        for _ in range(nwords):
            visited.append(0)
        var stack = List[Int]()
        var start = start_opt.value()
        if _mark_visited(visited, start):
            stack.append(start)
        while len(stack) > 0:
            var fn_idx = stack.pop()
            var fn_name = ast.functions[fn_idx].name
            var hit = deriv_fns.get(fn_name)
            if hit:
                var pair = hit.value()
                raise WgslError.at(
                    pair[1],
                    "`" + pair[0] + "` in helper '" + fn_name + "' is only valid in fragment shaders (called from @"
                    + stage + " entry point '" + ep.name + "')",
                )
            for callee in fn_usage.callees_of(fn_idx):
                if _mark_visited(visited, callee):
                    stack.append(callee)


def is_valid_storage_format(format: String) -> Bool:
    return format in _storage_formats()


def _storage_formats() -> List[String]:
    return [
        "rgba32float", "rgba16float", "r32float", "rgba8unorm", "rgba8snorm", "rgba32sint",
        "rgba16sint", "rgba8sint", "r32sint", "rgba32uint", "rgba16uint", "rgba8uint",
        "r32uint", "rg32float", "rg16float", "rg11b10ufloat", "r16float", "rgba16unorm",
        "rgb10a2unorm", "rg16unorm", "rg8unorm", "r16unorm", "r8unorm", "rgba16snorm",
        "rg16snorm", "rg8snorm", "r16snorm", "r8snorm", "rg32sint", "rg16sint", "rg8sint",
        "r16sint", "r8sint", "rgb10a2uint", "rg32uint", "rg16uint", "rg8uint", "r16uint",
        "r8uint", "bgra8unorm",
    ]


def resolve_storage_texture(name: String, args: List[TemplateArg], span: Span) raises WgslError -> Tuple[Type, Int]:
    """Validates `texture_storage_*<format, access>` (upstream resolve_storage_texture)."""
    if len(args) != 2:
        raise WgslError.at(span, name + "<> expects 2 template arguments, got " + String(len(args)))
    var format: String
    match args[0]:
        case TemplateArg.TypeArg(TypeExpr.Named(f)):
            if not is_valid_storage_format(f):
                raise WgslError.at(span, "unsupported storage texture format '" + f + "'")
            format = f
        case _:
            raise WgslError.at(span, "expected storage texture format identifier")
    var access: AccessMode
    match args[1]:
        case TemplateArg.TypeArg(TypeExpr.Named(a)):
            if a == "read":
                access = AccessMode.Read
            elif a == "write":
                access = AccessMode.Write
            elif a == "read_write":
                access = AccessMode.ReadWrite
            else:
                raise WgslError.at(span, "storage texture access mode must be 'read', 'write', or 'read_write'")
        case _:
            raise WgslError.at(span, "storage texture access mode must be 'read', 'write', or 'read_write'")
    return (Type.TextureStorage2d(format, access), 0)
