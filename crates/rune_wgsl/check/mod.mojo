# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WGSL semantic validation, constant evaluation, and std140/std430/WGSL struct layouter.

Layout of the check module (Mojo has no cyclic imports, so the upstream cycle is broken here):
- shared_types_103_3.mojo: Scalar, Type, ConstValue, layout and entry-point records, CheckCtx,
  and the abstractness helpers. Re-exported below for callers that import from check.mod.
- enable.mojo, io.mojo: independent of the rest of the module.
- eval.mojo, ops.mojo, matrix.mojo: expression, operator and type-resolution passes.
- order.mojo: declaration ordering and struct layout (imports matrix, io, eval).
- body.mojo, tex_builtins.mojo: function-body checks (import everything above).
- mod.mojo (this file): validate_module, which imports all of them and nothing imports it back."""

from std.collections import Dict, Set

from rune_wgsl.ast import AccessMode, AddressSpace, AttrArg, Expr, FnDecl, Literal, Module, TypeExpr
from rune_wgsl.check.body import validate_all_bodies
from rune_wgsl.check.enable import validate_enables
from rune_wgsl.check.eval import (
    ConstEnv,
    LocalConst,
    ScalarEnv,
    env_check,
    eval_const_in,
    materialize_abstract,
    const_value_type,
    scalar_type_hint,
)
from rune_wgsl.check.io import attr_u32, collect_entry_point, validate_helper_builtins
from rune_wgsl.check.matrix import contains_runtime_sized_array, resolve_type_at_depth
from rune_wgsl.check.order import resolve_module_declarations, resolve_type_with_uniform
from rune_wgsl.check.shared_types_103_3 import (
    AbsVec,
    CheckCtx,
    ConstValue,
    EntryPointInfo,
    FieldBinding,
    FieldLayout,
    GlobalBindingInfo,
    MAX_CHECK_DEPTH,
    OverrideInfo,
    Scalar,
    StructLayout,
    Type,
    checked_round_up,
    const_as_u32,
    new_check_ctx,
    parse_mat_alias,
    parse_mat_dims,
    round_up,
)
from rune_wgsl.lexer import Span, WgslError
from rune_wgsl.lib import WgslCapabilities, WgslStage


@fieldwise_init
struct ValidatedModule(Copyable, Movable):
    """Validated WGSL module with its AST, resolved struct layouts, evaluated constants/overrides,
    and reflected entry points and bindings."""

    var ast: Module
    var structs: Dict[String, StructLayout]
    var uniform_structs: Dict[String, StructLayout]
    var consts: Dict[String, ConstValue]
    var overrides: Dict[String, OverrideInfo]
    var entry_points_list: List[EntryPointInfo]
    var globals_list: List[GlobalBindingInfo]
    var aliases: Dict[String, Type]

    def entry_points(self) -> List[EntryPointInfo]:
        return self.entry_points_list.copy()

    def entry_point(self, name: String) -> Optional[EntryPointInfo]:
        for e in self.entry_points_list:
            if e.name == name:
                return e.copy()
        return None

    def struct_layout(self, name: String) -> Optional[StructLayout]:
        var s = self.structs.get(name)
        if s:
            return s.value().copy()
        return None

    def struct_layout_for(self, name: String, is_uniform: Bool) -> Optional[StructLayout]:
        if is_uniform:
            var u = self.uniform_structs.get(name)
            if u:
                return u.value().copy()
        return self.struct_layout(name)

    def globals(self) -> List[GlobalBindingInfo]:
        return self.globals_list.copy()

    def has_function(self, name: String) -> Bool:
        for f in self.ast.functions:
            if f.name == name:
                return True
        return False

    def const_value(self, name: String) -> Optional[ConstValue]:
        return self.consts.get(name)

    def const_u32(self, name: String) -> Optional[UInt32]:
        var v = self.const_value(name)
        if not v:
            return None
        return const_as_u32(v.value())

    def const_i32(self, name: String) -> Optional[Int32]:
        var v = self.const_value(name)
        if not v:
            return None
        return const_as_i32_opt(v.value())

    def const_f32(self, name: String) -> Optional[Float32]:
        var v = self.const_value(name)
        if not v:
            return None
        return const_as_f32_opt(v.value())

    def const_bool(self, name: String) -> Optional[Bool]:
        var v = self.const_value(name)
        if not v:
            return None
        return const_as_bool_opt(v.value())

    def override_default(self, name: String) -> Optional[ConstValue]:
        var o = self.overrides.get(name)
        if not o:
            return None
        return o.value().default_value

    def override_u32(self, name: String) -> Optional[UInt32]:
        var v = self.override_default(name)
        if not v:
            return None
        return const_as_u32(v.value())

    def override_bool(self, name: String) -> Optional[Bool]:
        var v = self.override_default(name)
        if not v:
            return None
        return const_as_bool_opt(v.value())

    def override_f32(self, name: String) -> Optional[Float32]:
        var v = self.override_default(name)
        if not v:
            return None
        return const_as_f32_opt(v.value())

    def eval_const_u32(self, expr: Expr) -> Optional[UInt32]:
        try:
            var v = eval_const_in(self.consts, expr, None, Span(), 0)
            return const_as_u32(v)
        except:
            return None


def const_as_i32_opt(v: ConstValue) -> Optional[Int32]:
    match v:
        case ConstValue.I32(x):
            return x
        case ConstValue.U32(x):
            if x > 2147483647:
                return None
            return Int32(x)
        case ConstValue.AbstractInt(x):
            if x < -2147483648 or x > 2147483647:
                return None
            return Int32(x)
        case _:
            return None


def const_as_f32_opt(v: ConstValue) -> Optional[Float32]:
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


def const_as_bool_opt(v: ConstValue) -> Optional[Bool]:
    match v:
        case ConstValue.Bool(x):
            return x
        case _:
            return None


def infer_const_type(ctx: CheckCtx, expr: Expr) -> Type:
    """Type of an untyped initializer (upstream CheckCtx::infer_const_type)."""
    match expr:
        case Expr.Lit(lit):
            match lit:
                case Literal.Bool(_):
                    return Type.Scalar(Scalar.Bool)
                case Literal.Int(_, suf):
                    if suf and suf.value() == "u":
                        return Type.Scalar(Scalar.U32)
                    return Type.Scalar(Scalar.I32)
                case Literal.Float(_, suf):
                    if suf and suf.value() == "h":
                        return Type.Scalar(Scalar.F16)
                    return Type.Scalar(Scalar.F32)
        case Expr.Call(callee, targs, _):
            var te: TypeExpr
            if len(targs) == 0:
                te = TypeExpr.Named(callee)
            else:
                te = TypeExpr.Template(callee, targs.copy())
            try:
                return resolve_type_at_depth(ctx, te, Span(), False, 0)[0]
            except:
                return Type.Scalar(Scalar.F32)
        case _:
            pass
    return Type.Scalar(Scalar.F32)


def _resolve(ctx: CheckCtx, t: TypeExpr, span: Span) raises WgslError -> Type:
    return resolve_type_at_depth(ctx, t, span, False, 0)[0]


def _check_frag_depth_one(
    f: FnDecl, binding: Optional[FieldBinding], ty: Type, allow: Bool
) raises WgslError:
    if not binding:
        return
    var is_frag = False
    match binding.value():
        case FieldBinding.Builtin(n):
            is_frag = n == "frag_depth"
        case _:
            pass
    if not is_frag:
        return
    if not allow:
        raise WgslError.at(f.span, "@builtin(frag_depth) is only valid on fragment outputs")
    var is_f32 = False
    match ty:
        case Type.Scalar(s):
            is_f32 = s == Scalar.F32
        case _:
            pass
    if not is_f32:
        raise WgslError.at(f.span, "@builtin(frag_depth) requires type f32")


def validate_frag_depth(ctx: CheckCtx, f: FnDecl, ep: EntryPointInfo) raises WgslError:
    var out_ok = ep.stage == WgslStage.Fragment
    for io in ep.inputs:
        _check_frag_depth_one(f, io.binding, io.ty, False)
        match io.ty:
            case Type.Struct(sn):
                var sl = ctx.structs.get(sn)
                if sl:
                    for fl in sl.value().fields:
                        _check_frag_depth_one(f, fl.binding, fl.ty, False)
            case _:
                pass
    if ep.output:
        var o = ep.output.value().copy()
        _check_frag_depth_one(f, o.binding, o.ty, out_ok)
        match o.ty:
            case Type.Struct(sn2):
                var sl2 = ctx.structs.get(sn2)
                if sl2:
                    for fl2 in sl2.value().fields:
                        _check_frag_depth_one(f, fl2.binding, fl2.ty, out_ok)
            case _:
                pass


def validate_module(mut ast: Module, caps: WgslCapabilities) raises WgslError -> ValidatedModule:
    """Validates a parsed module and builds its ValidatedModule (upstream validate_module)."""
    var dual_enabled = validate_enables(ast.enables, caps)
    var ctx = new_check_ctx(dual_enabled)

    # 1-2. Detect cycles/duplicates and resolve module-scope consts, aliases and structs in dependency order.
    resolve_module_declarations(ast, ctx)

    # 3. Evaluate overrides, with the module const tables extended by each override that has a default.
    var f16_names = ctx.f16_consts.copy()
    var override_consts = ctx.consts.copy()
    var override_names = ctx.composite_consts.copy()
    var no_overrides = Set[String]()
    for o in ast.overrides:
        var declared_ty: Optional[Type] = None
        if o.ty:
            declared_ty = _resolve(ctx, o.ty.value(), o.span)
        var hint: Optional[TypeExpr] = None
        if declared_ty:
            hint = scalar_type_hint(declared_ty.value())
        if not hint:
            hint = o.ty.copy()
        var eval_res: Optional[Tuple[ConstValue, Bool]] = None
        if o.init:
            var env = ConstEnv(
                ScalarEnv(override_consts.copy(), List[LocalConst](), f16_names.copy()),
                override_names.copy(),
                False,
                no_overrides.copy(),
                ctx.structs.copy(),
                ctx.aliases.copy(),
                o.span,
            )
            var cv = env_check(env, o.init.value(), hint, 0)
            if cv:
                eval_res = (cv.value().v, cv.value().f16)
        var default_val: Optional[ConstValue] = None
        if eval_res:
            var v = eval_res.value()[0]
            if not declared_ty:
                default_val = materialize_abstract(v, o.span)
            else:
                default_val = v
        var ty: Type
        if declared_ty:
            ty = declared_ty.value()
        elif default_val and eval_res:
            ty = const_value_type(default_val.value(), eval_res.value()[1])
        elif o.init:
            ty = infer_const_type(ctx, o.init.value())
        else:
            ty = Type.Scalar(Scalar.F32)
        if eval_res and eval_res.value()[1]:
            f16_names.add(o.name)
        if default_val:
            if o.name not in override_consts:
                override_consts[o.name] = default_val.value()
        else:
            override_names.add(o.name)
        ctx.overrides[o.name] = OverrideInfo(ty, default_val)

    # 4. Resolve globals and binding coordinates.
    var globals = List[GlobalBindingInfo]()
    var seen_global_names = Set[String]()
    for g in ast.globals:
        if g.name in seen_global_names:
            raise WgslError.at(g.span, "duplicate global '" + g.name + "'")
        seen_global_names.add(g.name)
        if (
            g.name in ctx.consts
            or g.name in ctx.composite_consts
            or g.name in ctx.overrides
            or g.name in ctx.structs
            or g.name in ctx.aliases
        ):
            raise WgslError.at(
                g.span,
                "duplicate global declaration '" + g.name + "' (conflicts with module declaration)",
            )
        if g.init:
            if g.space != AddressSpace.Private:
                raise WgslError.at(
                    g.span,
                    "global '" + g.name + "' cannot have an initializer in " + _space_name(g.space) + " address space",
                )
            var env2 = ConstEnv(
                ScalarEnv(override_consts.copy(), List[LocalConst](), f16_names.copy()),
                override_names.copy(),
                False,
                no_overrides.copy(),
                ctx.structs.copy(),
                ctx.aliases.copy(),
                g.span,
            )
            _ = env_check(env2, g.init.value(), g.ty, 0)
        var gty: Type
        if g.ty:
            gty = resolve_type_with_uniform(ctx, g.ty.value(), g.span, g.space == AddressSpace.Uniform)
        elif g.init:
            gty = infer_const_type(ctx, g.init.value())
        else:
            raise WgslError.at(g.span, "global '" + g.name + "' requires type annotation")
        if g.space != AddressSpace.Storage and contains_runtime_sized_array(ctx.structs, gty):
            raise WgslError.at(
                g.span,
                "runtime-sized array in global '" + g.name + "' is only valid in storage address space",
            )
        for attr_name in ["group", "binding"]:
            var count = 0
            for a in g.attrs:
                if a.name == attr_name:
                    count += 1
            if count > 1:
                raise WgslError.at(g.span, "duplicate @" + attr_name + " attribute on '" + g.name + "'")
        var group = attr_u32(ctx, g.attrs, "group")
        var binding = attr_u32(ctx, g.attrs, "binding")
        if g.space == AddressSpace.Immediate and not caps.contains(WgslCapabilities.immediates()):
            raise WgslError.at(g.span, "var<immediate> requires WgslCapabilities::IMMEDIATES")
        var is_ext = False
        match gty:
            case Type.TextureExternal():
                is_ext = True
            case _:
                pass
        if is_ext and not caps.contains(WgslCapabilities.external_texture()):
            raise WgslError.at(g.span, "texture_external requires WgslCapabilities::EXTERNAL_TEXTURE")
        var access = g.access
        if g.space == AddressSpace.Storage and not g.access:
            access = AccessMode.Read
        globals.append(GlobalBindingInfo(g.name, g.space, access, group, binding, gty))

    # 5. Validate functions and collect entry points.
    var seen_fns = Set[String]()
    var entry_points = List[EntryPointInfo]()
    for f in ast.functions:
        if f.name in seen_fns:
            raise WgslError.at(f.span, "duplicate function '" + f.name + "'")
        seen_fns.add(f.name)
        if f.name in seen_global_names:
            raise WgslError.at(
                f.span, "duplicate function declaration '" + f.name + "' (conflicts with global)"
            )
        var stage_opt: Optional[WgslStage] = None
        var wg_size = List[UInt32]()
        wg_size.append(1)
        wg_size.append(1)
        wg_size.append(1)
        for attr in f.attrs:
            if attr.name == "vertex":
                stage_opt = WgslStage.Vertex
            elif attr.name == "fragment":
                stage_opt = WgslStage.Fragment
            elif attr.name == "compute":
                stage_opt = WgslStage.Compute
            elif attr.name == "workgroup_size":
                var idx = 0
                for arg in attr.args:
                    if idx >= 3:
                        break
                    match arg:
                        case AttrArg.ExprArg(e):
                            var v = const_as_u32(eval_const_in(override_consts, e, None, attr.span, 0))
                            if not v:
                                raise WgslError.at(attr.span, "workgroup_size must be positive integer")
                            if v.value() == 0:
                                raise WgslError.at(attr.span, "workgroup_size dimension cannot be 0")
                            wg_size[idx] = v.value()
                        case _:
                            pass
                    idx += 1
        var param_tys = List[Type]()
        for p in f.params:
            var pt = _resolve(ctx, p.ty, p.span)
            var inner = pt
            var is_storage_ptr = False
            match pt:
                case Type.Ptr(sp, pinner, _):
                    inner = pinner[]
                    is_storage_ptr = sp == AddressSpace.Storage
                case _:
                    pass
            if not is_storage_ptr and contains_runtime_sized_array(ctx.structs, inner):
                raise WgslError.at(
                    p.span,
                    "parameter '" + p.name + "' cannot contain a runtime-sized array outside ptr<storage, ...>",
                )
            param_tys.append(pt)
        var return_ty: Optional[Type] = None
        if f.return_ty:
            return_ty = _resolve(ctx, f.return_ty.value(), f.span)
        if stage_opt:
            var ep = collect_entry_point(ctx, f, stage_opt.value(), wg_size, param_tys, return_ty)
            validate_frag_depth(ctx, f, ep)
            entry_points.append(ep^)
        else:
            validate_helper_builtins(f)

    # 6. Validate function bodies (undefined identifiers, immutability, return types, arity).
    validate_all_bodies(ast, ctx, globals)
    for entry in ctx.overrides.items():
        var name = entry.key
        var dv = entry.value.default_value
        if dv:
            if name not in ctx.consts:
                ctx.consts[name] = dv.value()

    return ValidatedModule(
        ast.copy(),
        ctx.structs.copy(),
        ctx.uniform_structs.copy(),
        ctx.consts.copy(),
        ctx.overrides.copy(),
        entry_points^,
        globals^,
        ctx.aliases.copy(),
    )


def _space_name(s: AddressSpace) -> String:
    if s == AddressSpace.Function:
        return "Function"
    if s == AddressSpace.Private:
        return "Private"
    if s == AddressSpace.Workgroup:
        return "Workgroup"
    if s == AddressSpace.Uniform:
        return "Uniform"
    if s == AddressSpace.Storage:
        return "Storage"
    if s == AddressSpace.Immediate:
        return "Immediate"
    return "Handle"
