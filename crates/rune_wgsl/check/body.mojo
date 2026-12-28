# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/body.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Function-body semantic validation: identifier resolution, mutability/storage-access checks,
return-type compatibility, loop/switch control-flow rules, and call arity checking.

Closure replacements. Upstream passes `&|n| self.lookup_scalar_const(n)` and
`&|n| self.lookup_abs_vec(n)` to the operator and builtin validators. Here each call site builds
an explicit table from the current scopes first:
- scalar_table(): module consts, with globals removed and local const bindings applied
  (same answers as lookup_scalar_const for every name).
- abs_table(): abstract-vector flags, with globals set to (false, false) and local bindings applied.
- arg_ms: one flag per call argument (upstream `&|e| self.expr_is_ms_tex(e)`).
upstream's thread-local probe map is passed explicitly as `abs_vecs` to the probe checkers too."""

from std.collections import Dict, Set
from std.memory import ArcPointer

from rune_wgsl.ast import (
    AccessMode,
    AddressSpace,
    AssignOp,
    Attribute,
    Expr,
    FnDecl,
    Literal,
    Module,
    Stmt,
    SwitchCase,
    TemplateArg,
    TypeExpr,
    UnOp,
)
from rune_wgsl.check.eval import (
    ConstEnv,
    ConstState,
    LocalConst,
    ScalarEnv,
    env_check,
    env_eval_scalar,
    record_switch_case_value,
    scalar_type_hint,
)
from rune_wgsl.check.io import FnUsageCsr, validate_entry_point_bindings, validate_entry_point_derivatives
from rune_wgsl.check.matrix import (
    assign_to_bin,
    check_member_ty,
    collect_type_idents,
    contains_runtime_sized_array,
    index_result_ty,
    detect_const_cycles,
    resolve_type_at_depth,
    validate_call_graph,
)
from rune_wgsl.check.ops import (
    block_always_returns,
    check_binary_type,
    check_unary_type,
    resolve_std_builtin_return,
    resolve_type_ctor,
    stmt_span,
    types_return_compatible,
    validate_struct_ctor_args,
    vec_abstractness,
)
from rune_wgsl.check.shared_types_103_3 import (
    AbsVec,
    CheckCtx,
    ConstValue,
    GlobalBindingInfo,
    MAX_CHECK_DEPTH,
    Scalar,
    Type,
    debug_type,
    is_abstract_int_expr_in,
    parse_mat_dims,
    scalar_str,
    try_i32_from_int,
    try_u32,
    types_compatible_with_expr_in,
)
from rune_wgsl.check.tex_builtins import (
    compute_probe_abs_vecs,
    is_ast_multisampled_tex,
    is_derivative_builtin,
    resolve_math_or_derivative_builtin,
    resolve_texture_builtin_return,
)
from rune_wgsl.lexer import Span, WgslError
from rune_wgsl.lib import WgslStage


@fieldwise_init
struct View(Copyable, ImplicitlyCopyable, Movable):
    """Storage-view of a reference: address space and access mode (upstream (AddressSpace, AccessMode))."""

    var space: AddressSpace
    var access: AccessMode


@fieldwise_init
struct Binding(Copyable, ImplicitlyCopyable, Movable):
    """One named binding in a scope (upstream Binding)."""

    var ty: Type
    var view: Optional[View]
    var const_state: ConstState
    var const_val: Optional[ConstValue]
    var abs_vec: AbsVec
    var is_ms_tex: Bool


@fieldwise_init
struct FnSig(Copyable, Movable):
    """Signature of a module function (upstream FnSig)."""

    var index: Int
    var param_tys: List[Type]
    var param_ms: List[Bool]
    var ret_ty: Type


def _stage_of_attrs(attrs: List[Attribute]) -> Optional[WgslStage]:
    for a in attrs:
        if a.name == "vertex":
            return WgslStage.Vertex
        if a.name == "fragment":
            return WgslStage.Fragment
        if a.name == "compute":
            return WgslStage.Compute
    return None


def validate_all_bodies(ast: Module, ctx: CheckCtx, globals: List[GlobalBindingInfo]) raises WgslError:
    """Validates every function body after module declarations are resolved (upstream validate_all_bodies)."""
    var fn_sigs = Dict[String, FnSig]()
    for idx in range(len(ast.functions)):
        var f = ast.functions[idx].copy()
        var ret_ty = Type.Void()
        if f.return_ty:
            ret_ty = resolve_type(ctx, f.return_ty.value(), f.span)
        var param_tys = List[Type]()
        var param_ms = List[Bool]()
        for p in f.params:
            param_tys.append(resolve_type(ctx, p.ty, p.span))
            param_ms.append(is_ast_multisampled_tex(ast, p.ty))
        fn_sigs[f.name] = FnSig(idx, param_tys.copy(), param_ms.copy(), ret_ty)

    var global_names = Dict[String, Int]()
    var global_bind = List[Binding]()
    for idx in range(len(globals)):
        var g = globals[idx].copy()
        var view: Optional[View] = None
        if g.space == AddressSpace.Private or g.space == AddressSpace.Workgroup:
            view = View(g.space, AccessMode.ReadWrite)
        elif g.space == AddressSpace.Storage:
            var acc = AccessMode.Read
            if g.access:
                acc = g.access.value()
            view = View(g.space, acc)
        elif g.space == AddressSpace.Uniform:
            view = View(g.space, AccessMode.Read)
        var is_ms = False
        if idx < len(ast.globals):
            var gd = ast.globals[idx].copy()
            if gd.ty:
                is_ms = is_ast_multisampled_tex(ast, gd.ty.value())
        global_names[g.name] = idx
        global_bind.append(Binding(g.ty, view, ConstState.NotConst, None, (False, False), is_ms))

    var abs_vecs = compute_probe_abs_vecs(ast, ctx.consts.copy())
    var const_types = resolve_const_types(ast, ctx, abs_vecs)
    validate_call_graph(ast.functions)
    var fn_usage = FnUsageCsr(ast.functions)
    var deriv_fns = Dict[String, Tuple[String, Span]]()

    for f in ast.functions:
        var stage = _stage_of_attrs(f.attrs)
        var sig = fn_sigs.get(f.name).value().copy()
        var scopes_names = List[String]()
        var scopes = List[Binding]()
        for i in range(len(f.params)):
            scopes_names.append(f.params[i].name)
            scopes.append(Binding(sig.param_tys[i], None, ConstState.NotConst, None, (False, False), sig.param_ms[i]))
        var bc = BodyChecker(
            ctx.copy(),
            fn_sigs.copy(),
            global_names.copy(),
            global_bind.copy(),
            const_types.copy(),
            abs_vecs.copy(),
            scopes_names^,
            scopes^,
            sig.ret_ty.copy(),
            stage,
        )
        bc.check_block(f.body)
        if not type_is_void(bc.ret_ty) and not block_always_returns(f.body):
            raise WgslError.at(
                f.span, "function '" + f.name + "' does not return a value on all control paths"
            )
        if bc.first_deriv:
            deriv_fns[f.name] = bc.first_deriv.value()
        fn_usage.push(bc.used_globals, bc.called_fns)
    validate_entry_point_derivatives(ast, fn_usage, deriv_fns)
    validate_entry_point_bindings(ast, globals, fn_usage)


def type_is_void(t: Type) -> Bool:
    match t:
        case Type.Void():
            return True
        case _:
            return False


def resolve_type(ctx: CheckCtx, expr: TypeExpr, span: Span) raises WgslError -> Type:
    return resolve_type_at_depth(ctx, expr, span, False, 0)[0]


def resolve_const_types(ast: Module, ctx: CheckCtx, abs_vecs: Dict[String, AbsVec]) raises WgslError -> Dict[String, Type]:
    """Type of every module-scope const, override and private global (upstream resolve_const_types)."""
    detect_const_cycles(ast.consts)
    var empty_fns = Dict[String, FnSig]()
    var empty_globals = Dict[String, Int]()
    var empty_bind = List[Binding]()
    var const_lookup = ctx.consts.copy()
    var const_only = Dict[String, Type]()
    for c in ast.consts:
        if c.ty:
            const_only[c.name] = resolve_type(ctx, c.ty.value(), c.span)
    # ast.consts is already in topological order from order.resolve_module_declarations.
    for c in ast.consts:
        var probe = BodyChecker.new_probe(ctx, empty_fns, empty_globals, empty_bind, const_only, abs_vecs)
        var init_ty = probe.check_expr(c.init, c.span)
        var declared = const_only.get(c.name)
        if declared:
            var d = declared.value()
            if not types_compatible_with_expr_in(d, init_ty, c.init, const_lookup):
                raise WgslError.at(
                    c.span,
                    "const '" + c.name + "' initializer type mismatch: expected " + debug_type(d)
                    + ", got " + debug_type(init_ty),
                )
        else:
            const_only[c.name] = init_ty
    var all_types = const_only^
    for o in ast.overrides:
        var declared2: Optional[Type] = None
        if o.ty:
            declared2 = resolve_type(ctx, o.ty.value(), o.span)
        var init_ty2: Optional[Type] = None
        if o.init:
            var probe2 = BodyChecker.new_probe(ctx, empty_fns, empty_globals, empty_bind, all_types, abs_vecs)
            init_ty2 = probe2.check_expr(o.init.value(), o.span)
        var final_ty: Type
        if declared2 and init_ty2 and Bool(o.init):
            var d2 = declared2.value()
            var it2 = init_ty2.value()
            if not types_compatible_with_expr_in(d2, it2, o.init.value(), const_lookup):
                raise WgslError.at(
                    o.span,
                    "override '" + o.name + "' initializer type mismatch: expected " + debug_type(d2)
                    + ", got " + debug_type(it2),
                )
            final_ty = d2
        elif declared2:
            final_ty = declared2.value()
        elif init_ty2:
            final_ty = init_ty2.value()
        else:
            final_ty = Type.Scalar(Scalar.F32)
        all_types[o.name] = final_ty
    # WGSL section 7.3: private global initializers must be const- or override-expressions.
    var probe3 = BodyChecker.new_probe(ctx, empty_fns, empty_globals, empty_bind, all_types, abs_vecs)
    for g in ast.globals:
        if g.space == AddressSpace.Private and g.init:
            var init_ty3 = probe3.check_expr(g.init.value(), g.span)
            if g.ty:
                var declared3 = resolve_type(ctx, g.ty.value(), g.span)
                if not types_compatible_with_expr_in(declared3, init_ty3, g.init.value(), const_lookup):
                    raise WgslError.at(
                        g.span,
                        "private global '" + g.name + "' initializer type mismatch: expected "
                        + debug_type(declared3) + ", got " + debug_type(init_ty3),
                    )
    return all_types^


struct BodyChecker(Movable):
    """Per-function checker (upstream BodyChecker). Owns copies of the tables it reads."""

    var ctx: CheckCtx
    var fn_sigs: Dict[String, FnSig]
    var global_names: Dict[String, Int]
    var global_bind: List[Binding]
    var const_types: Dict[String, Type]
    var abs_vecs: Dict[String, AbsVec]
    var scope_names: List[String]
    var scopes: List[Binding]
    var ret_ty: Type
    var stage: Optional[WgslStage]
    var loop_depth: Int
    var continuing_loop_floor: Int
    var switch_depth: Int
    var depth: Int
    var used_globals: List[Int]
    var called_fns: List[Int]
    var first_deriv: Optional[Tuple[String, Span]]

    def __init__(
        out self,
        var ctx: CheckCtx,
        var fn_sigs: Dict[String, FnSig],
        var global_names: Dict[String, Int],
        var global_bind: List[Binding],
        var const_types: Dict[String, Type],
        var abs_vecs: Dict[String, AbsVec],
        var scope_names: List[String],
        var scopes: List[Binding],
        var ret_ty: Type,
        stage: Optional[WgslStage],
    ):
        self.ctx = ctx^
        self.fn_sigs = fn_sigs^
        self.global_names = global_names^
        self.global_bind = global_bind^
        self.const_types = const_types^
        self.abs_vecs = abs_vecs^
        self.scope_names = scope_names^
        self.scopes = scopes^
        self.ret_ty = ret_ty^
        self.stage = stage
        self.loop_depth = 0
        self.continuing_loop_floor = 0
        self.switch_depth = 0
        self.depth = 0
        self.used_globals = List[Int]()
        self.called_fns = List[Int]()
        self.first_deriv = None

    @staticmethod
    def new_probe(
        ctx: CheckCtx,
        fn_sigs: Dict[String, FnSig],
        global_names: Dict[String, Int],
        global_bind: List[Binding],
        const_types: Dict[String, Type],
        abs_vecs: Dict[String, AbsVec],
    ) -> BodyChecker:
        return BodyChecker(
            ctx.copy(),
            fn_sigs.copy(),
            global_names.copy(),
            global_bind.copy(),
            const_types.copy(),
            abs_vecs.copy(),
            List[String](),
            List[Binding](),
            Type.Void(),
            None,
        )

    def find_local(self, name: String) -> Optional[Binding]:
        var i = len(self.scopes) - 1
        while i >= 0:
            if self.scope_names[i] == name:
                return self.scopes[i]
            i -= 1
        return None

    def _find_local_index(self, name: String) -> Optional[Int]:
        var i = len(self.scopes) - 1
        while i >= 0:
            if self.scope_names[i] == name:
                return i
            i -= 1
        return None

    def scalar_table(self) -> Dict[String, ConstValue]:
        """Scalar constants visible at this point (see module docstring)."""
        var table = Dict[String, ConstValue]()
        for entry in self.ctx.consts.items():
            if entry.key not in self.global_names:
                table[entry.key] = entry.value
        for i in range(len(self.scopes)):
            var name = self.scope_names[i]
            var b = self.scopes[i].copy()
            if b.const_state == ConstState.Known and b.const_val:
                table[name] = b.const_val.value()
            elif name in table:
                table = _dict_without(table, name)
        return table^

    def abs_table(self) -> Dict[String, AbsVec]:
        var table = self.abs_vecs.copy()
        for gname in self.global_names:
            table[gname] = (False, False)
        for i in range(len(self.scopes)):
            table[self.scope_names[i]] = self.scopes[i].abs_vec
        return table^

    def f16_names(self) -> Set[String]:
        var out = Set[String]()
        for name in self.const_types:
            var t = self.const_types.get(name).value().copy()
            match t:
                case Type.Scalar(s):
                    if s == Scalar.F16:
                        out.add(name)
                case _:
                    pass
        return out^

    def local_consts(self) -> List[LocalConst]:
        var out = List[LocalConst]()
        for i in range(len(self.scopes)):
            var b = self.scopes[i].copy()
            var is_f16 = False
            match b.ty:
                case Type.Scalar(s):
                    is_f16 = s == Scalar.F16
                case _:
                    pass
            out.append(LocalConst(self.scope_names[i], b.const_state, b.const_val, is_f16))
        return out^

    def const_env(self, span: Span) -> ConstEnv:
        var scalars = ScalarEnv(self.ctx.consts.copy(), self.local_consts(), self.f16_names())
        return ConstEnv(
            scalars^,
            self.ctx.composite_consts.copy(),
            False,
            Set[String](),
            self.ctx.structs.copy(),
            self.ctx.aliases.copy(),
            span,
        )

    def expr_is_ms_tex(self, expr: Expr) -> Bool:
        match expr:
            case Expr.Ident(name):
                var lb = self.find_local(name)
                if lb:
                    return lb.value().is_ms_tex
                var gi = self.global_names.get(name)
                if gi:
                    return self.global_bind[gi.value()].is_ms_tex
                return False
            case _:
                return False

    def lookup(mut self, name: String) -> Optional[Tuple[Type, Optional[View]]]:
        var li = self._find_local_index(name)
        if li:
            var b = self.scopes[li.value()].copy()
            return (b.ty, b.view)
        var gi = self.global_names.get(name)
        if gi:
            var idx = gi.value()
            self.used_globals.append(idx)
            var g = self.global_bind[idx].copy()
            return (g.ty, g.view)
        var ct = self.const_types.get(name)
        if ct:
            return (ct.value(), Optional[View]())
        return None

    def check_block(mut self, stmts: List[Stmt]) raises WgslError:
        var mark = len(self.scopes)
        for s in stmts:
            self.check_stmt(s)
        self._truncate(mark)

    def _truncate(mut self, mark: Int):
        while len(self.scopes) > mark:
            _ = self.scopes.pop()
            _ = self.scope_names.pop()

    def _insert_local(mut self, name: String, binding: Binding):
        self.scope_names.append(name)
        self.scopes.append(binding)

    def check_stmt(mut self, stmt: Stmt) raises WgslError:
        self.depth += 1
        if self.depth > Int(MAX_CHECK_DEPTH):
            raise WgslError.at(stmt_span(stmt), "expression exceeds maximum validation depth")
        self.check_stmt_inner(stmt)
        self.depth -= 1

    def _reject_runtime_array(self, name: String, ty: Type, span: Span) raises WgslError:
        if contains_runtime_sized_array(self.ctx.structs, ty):
            raise WgslError.at(
                span, "runtime-sized array is not allowed in local declaration '" + name + "'"
            )

    def check_stmt_inner(mut self, stmt: Stmt) raises WgslError:
        match stmt:
            case Stmt.Block(stmts):
                self.check_block(stmts)
            case Stmt.Let(name, ty, init, span):
                var init_ty = self.check_expr(init, span)
                var final_ty = init_ty
                if ty:
                    var declared = resolve_type(self.ctx, ty.value(), span)
                    if not types_compatible_with_expr_in(declared, init_ty, init, self.scalar_table()):
                        raise WgslError.at(
                            span,
                            "initializer type mismatch for '" + name + "': expected " + debug_type(declared)
                            + ", got " + debug_type(init_ty),
                        )
                    final_ty = declared
                self._reject_runtime_array(name, final_ty, span)
                var is_ms = self.expr_is_ms_tex(init)
                self._insert_local(name, Binding(final_ty, None, ConstState.NotConst, None, (False, False), is_ms))
            case Stmt.Const(name, ty, init, span):
                var init_ty2 = self.check_expr(init, span)
                var declared2: Optional[Type] = None
                if ty:
                    declared2 = resolve_type(self.ctx, ty.value(), span)
                var hint: Optional[TypeExpr] = None
                if declared2:
                    hint = scalar_type_hint(declared2.value())
                if not hint:
                    hint = ty.copy()
                var cv = env_check(self.const_env(span), init, hint, UInt32(self.depth))
                var const_val: Optional[ConstValue] = None
                if cv:
                    const_val = cv.value().v
                var final_ty2 = init_ty2
                if declared2:
                    var d = declared2.value()
                    if not types_compatible_with_expr_in(d, init_ty2, init, self.scalar_table()):
                        raise WgslError.at(
                            span,
                            "initializer type mismatch for '" + name + "': expected " + debug_type(d)
                            + ", got " + debug_type(init_ty2),
                        )
                    final_ty2 = d
                self._reject_runtime_array(name, final_ty2, span)
                var abs_vec: AbsVec = (False, False)
                if not ty:
                    abs_vec = vec_abstractness(self.scalar_table(), self.abs_table(), init)
                var state = ConstState.Opaque
                if const_val:
                    state = ConstState.Known
                self._insert_local(name, Binding(final_ty2, None, state, const_val, abs_vec, False))
            case Stmt.Var(name, ty, init, span):
                var init_ty3: Optional[Type] = None
                if init:
                    init_ty3 = self.check_expr(init.value(), span)
                var final_ty3: Type
                if ty and init_ty3:
                    var declared3 = resolve_type(self.ctx, ty.value(), span)
                    var it3 = init_ty3.value()
                    if not types_compatible_with_expr_in(declared3, it3, init.value(), self.scalar_table()):
                        raise WgslError.at(
                            span,
                            "var '" + name + "' initializer mismatch: expected " + debug_type(declared3)
                            + ", got " + debug_type(it3),
                        )
                    final_ty3 = declared3
                elif ty:
                    final_ty3 = resolve_type(self.ctx, ty.value(), span)
                elif init_ty3:
                    final_ty3 = init_ty3.value()
                else:
                    raise WgslError.at(span, "variable '" + name + "' requires type annotation or initializer")
                self._reject_runtime_array(name, final_ty3, span)
                self._insert_local(
                    name,
                    Binding(
                        final_ty3,
                        View(AddressSpace.Function, AccessMode.ReadWrite),
                        ConstState.NotConst,
                        None,
                        (False, False),
                        False,
                    ),
                )
            case Stmt.Assign(lhs, op, rhs, span):
                var lhs_ty = self.check_lvalue_mutable(lhs, span)
                var rhs_ty = self.check_expr(rhs, span)
                if op == AssignOp.Assign:
                    if not types_compatible_with_expr_in(lhs_ty, rhs_ty, rhs, self.scalar_table()):
                        raise WgslError.at(
                            span,
                            "assignment type mismatch: expected " + debug_type(lhs_ty) + ", got " + debug_type(rhs_ty),
                        )
                else:
                    var res_ty = check_binary_type(assign_to_bin(op), lhs_ty, rhs_ty, lhs, rhs, self.scalar_table(), span)
                    if not types_compatible_with_expr_in(lhs_ty, res_ty, rhs, self.scalar_table()):
                        raise WgslError.at(
                            span,
                            "compound assignment type mismatch: expected " + debug_type(lhs_ty) + ", got "
                            + debug_type(res_ty),
                        )
            case Stmt.PhonyAssign(rhs, span):
                _ = self.check_expr(rhs, span)
            case Stmt.IncrDecr(lhs, _, span):
                var lhs_ty2 = self.check_lvalue_mutable(lhs, span)
                var ok: Bool
                match lhs_ty2:
                    case Type.Scalar(s):
                        ok = s == Scalar.I32 or s == Scalar.U32
                    case _:
                        ok = False
                if not ok:
                    raise WgslError.at(
                        span, "increment/decrement target must be writable i32 or u32, got " + debug_type(lhs_ty2)
                    )
            case Stmt.Return(value, span):
                var ret = self.ret_ty.copy()
                var ret_void = type_is_void(ret)
                if ret_void and value:
                    raise WgslError.at(span, "void function cannot return a value")
                if ret_void:
                    return
                if not value:
                    raise WgslError.at(span, "non-void function must return a value")
                var got = self.check_expr(value.value(), span)
                if not types_return_compatible(ret, got):
                    raise WgslError.at(
                        span, "return type mismatch: expected " + debug_type(ret) + ", got " + debug_type(got)
                    )
            case Stmt.If(cond, then_body, else_body, span):
                var ct = self.check_expr(cond, span)
                if not (ct == Type.Scalar(Scalar.Bool)):
                    raise WgslError.at(span, "if condition must be bool, got " + debug_type(ct))
                self.check_block(then_body)
                if else_body:
                    self.check_block(else_body.value())
            case Stmt.For(init, cond, update, body, span):
                var mark = len(self.scopes)
                if init:
                    self.check_stmt(init.value()[])
                if cond:
                    var ct2 = self.check_expr(cond.value(), span)
                    if not (ct2 == Type.Scalar(Scalar.Bool)):
                        self._truncate(mark)
                        raise WgslError.at(span, "for condition must be bool, got " + debug_type(ct2))
                if update:
                    self.check_stmt(update.value()[])
                self.loop_depth += 1
                self.check_block(body)
                self.loop_depth -= 1
                self._truncate(mark)
            case Stmt.While(cond, body, span):
                var ct3 = self.check_expr(cond, span)
                if not (ct3 == Type.Scalar(Scalar.Bool)):
                    raise WgslError.at(span, "while condition must be bool, got " + debug_type(ct3))
                self.loop_depth += 1
                self.check_block(body)
                self.loop_depth -= 1
            case Stmt.Loop(body, continuing, _):
                var mark2 = len(self.scopes)
                self.loop_depth += 1
                for s in body:
                    self.check_stmt(s)
                if continuing:
                    var prev_floor = self.continuing_loop_floor
                    self.continuing_loop_floor = self.loop_depth
                    self.check_block(continuing.value())
                    self.continuing_loop_floor = prev_floor
                self.loop_depth -= 1
                self._truncate(mark2)
            case Stmt.Switch(selector, cases, span):
                self.check_switch(selector, cases, span)
            case Stmt.Break(span):
                if self.loop_depth == 0 and self.switch_depth == 0:
                    raise WgslError.at(span, "`break` outside loop or switch")
            case Stmt.Continue(span):
                if self.loop_depth == 0:
                    raise WgslError.at(span, "`continue` outside loop")
                if self.loop_depth <= self.continuing_loop_floor:
                    raise WgslError.at(span, "`continue` is not allowed directly inside `continuing`")
            case Stmt.Discard(span):
                if self.stage:
                    var st = self.stage.value()
                    if st == WgslStage.Vertex or st == WgslStage.Compute:
                        raise WgslError.at(span, "`discard` is only valid in fragment shaders")
            case Stmt.ExprStmt(e):
                _ = self.check_expr(e, Span())

    def check_switch(mut self, selector: Expr, cases: List[SwitchCase], span: Span) raises WgslError:
        var sel_ty = self.check_expr(selector, span)
        var sel_is_ai = is_abstract_int_expr_in(self.scalar_table(), selector)
        var sel_scalar: Scalar
        match sel_ty:
            case Type.Scalar(s):
                if not (s == Scalar.I32 or s == Scalar.U32):
                    raise WgslError.at(span, "switch selector must be i32 or u32, got " + debug_type(sel_ty))
                sel_scalar = s
            case _:
                raise WgslError.at(span, "switch selector must be i32 or u32, got " + debug_type(sel_ty))
        var default_count = 0
        var inferred: Optional[Scalar] = None
        if not sel_is_ai:
            inferred = sel_scalar
        var seen_i32 = Set[Int]()
        var seen_u32 = Set[Int]()
        var seen_ai = List[Int]()
        self.switch_depth += 1
        for c in cases:
            if c.is_default:
                default_count += 1
                if default_count > 1:
                    raise WgslError.at(span, "switch statement has duplicate `default` clause")
            for sel in c.selectors:
                var val = env_eval_scalar(self.const_env(span), sel, UInt32(self.depth))
                _ = self.check_expr(sel, span)
                record_switch_case_value(val, inferred, seen_i32, seen_u32, seen_ai, span)
            self.check_block(c.body)
        self.switch_depth -= 1
        if default_count == 0:
            raise WgslError.at(span, "switch statement must have a `default` clause")
        if sel_is_ai and inferred:
            var target_s = inferred.value()
            var ev: Optional[ConstValue]
            try:
                ev = env_eval_scalar(self.const_env(span), selector, UInt32(self.depth))
            except:
                ev = None
            if ev:
                match ev.value():
                    case ConstValue.AbstractInt(v):
                        var ok = True
                        if target_s == Scalar.U32:
                            ok = Bool(try_u32(v))
                        elif target_s == Scalar.I32:
                            ok = Bool(try_i32_from_int(v))
                        if not ok:
                            raise WgslError.at(
                                span, "switch selector " + String(v) + " out of " + scalar_str(target_s) + " range"
                            )
                    case _:
                        pass

    def check_lvalue_mutable(mut self, expr: Expr, span: Span) raises WgslError -> Type:
        var res = self.eval_place(expr, span, True)
        var ty = res[0]
        if res[1]:
            var v = res[1].value()
            if v.access == AccessMode.ReadWrite:
                return ty
            raise WgslError.at(span, "cannot assign to read-only reference")
        raise WgslError.at(span, "cannot assign to immutable or non-reference target")

    def eval_place(mut self, expr: Expr, span: Span, allow_vec_elem: Bool) raises WgslError -> Tuple[Type, Optional[View]]:
        self.depth += 1
        if self.depth > Int(MAX_CHECK_DEPTH):
            raise WgslError.at(span, "expression exceeds maximum validation depth")
        var out = self.eval_place_inner(expr, span, allow_vec_elem)
        self.depth -= 1
        return out

    def eval_place_inner(mut self, expr: Expr, span: Span, allow_vec_elem: Bool) raises WgslError -> Tuple[Type, Optional[View]]:
        match expr:
            case Expr.Ident(name):
                var r = self.lookup(name)
                if not r:
                    raise WgslError.at(span, "undefined identifier '" + name + "'")
                return r.value()
            case Expr.Unary(op, inner):
                if op == UnOp.Deref:
                    var t = self.check_expr(inner[], span)
                    match t:
                        case Type.Ptr(space, pinner, access):
                            return (pinner[], View(space, access))
                        case _:
                            raise WgslError.at(span, "cannot dereference non-pointer type " + debug_type(t))
                return (self.check_expr(expr, span), None)
            case Expr.Member(base, field):
                var bres = self.eval_place(base[], span, allow_vec_elem)
                var bt = bres[0]
                var bv = bres[1]
                var deref = bt
                var view = bv
                match bt:
                    case Type.Ptr(space, pinner, access):
                        deref = pinner[]
                        view = View(space, access)
                    case _:
                        pass
                var ty = check_member_ty(self.ctx, deref, field, span)
                var out: Optional[View] = None
                match deref:
                    case Type.Struct(_):
                        out = view
                    case Type.Vec(_, _):
                        if allow_vec_elem and len(field.as_bytes()) == 1:
                            out = view
                    case _:
                        pass
                return (ty, out)
            case Expr.Index(base, index):
                var bres2 = self.eval_place(base[], span, allow_vec_elem)
                var bt2 = bres2[0]
                var bv2 = bres2[1]
                _ = self.check_expr(index[], span)
                var deref2 = bt2
                var view2 = bv2
                match bt2:
                    case Type.Ptr(space2, pinner2, access2):
                        deref2 = pinner2[]
                        view2 = View(space2, access2)
                    case _:
                        pass
                var out2: Optional[View] = None
                match deref2:
                    case Type.Array(_, _, _):
                        out2 = view2
                    case Type.Mat(_, _, _):
                        out2 = view2
                    case Type.Vec(_, _):
                        if allow_vec_elem:
                            out2 = view2
                    case _:
                        pass
                return (index_result_ty(deref2), out2)
            case _:
                return (self.check_expr(expr, span), None)

    def check_expr(mut self, expr: Expr, span: Span) raises WgslError -> Type:
        self.depth += 1
        if self.depth > Int(MAX_CHECK_DEPTH):
            raise WgslError.at(span, "expression exceeds maximum validation depth")
        var out = self.check_expr_inner(expr, span)
        self.depth -= 1
        return out

    def check_expr_inner(mut self, expr: Expr, span: Span) raises WgslError -> Type:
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
            case Expr.Ident(name):
                var r = self.lookup(name)
                if r:
                    return r.value()[0]
                raise WgslError.at(span, "undefined identifier '" + name + "'")
            case Expr.Unary(op, inner):
                if op == UnOp.AddrOf:
                    var res = self.eval_place(inner[], span, False)
                    var t = res[0]
                    if not res[1]:
                        raise WgslError.at(span, "cannot take address of non-reference expression")
                    var v = res[1].value()
                    match t:
                        case Type.Ptr(_, _, _):
                            raise WgslError.at(span, "cannot take address of pointer")
                        case _:
                            pass
                    return Type.Ptr(v.space, ArcPointer(t), v.access)
                if op == UnOp.Deref:
                    var t2 = self.check_expr(inner[], span)
                    match t2:
                        case Type.Ptr(_, pinner, _):
                            return pinner[]
                        case _:
                            raise WgslError.at(span, "cannot dereference non-pointer type " + debug_type(t2))
                var inner_ty = self.check_expr(inner[], span)
                return check_unary_type(op, inner_ty, inner[], self.scalar_table(), span)
            case Expr.Binary(op, left, right):
                var lt = self.check_expr(left[], span)
                var rt = self.check_expr(right[], span)
                return check_binary_type(op, lt, rt, left[], right[], self.scalar_table(), span)
            case Expr.Member(base, field):
                var bt = self.check_expr(base[], span)
                return check_member_ty(self.ctx, bt, field, span)
            case Expr.Index(base, index):
                var bt2 = self.check_expr(base[], span)
                _ = self.check_expr(index[], span)
                return index_result_ty(bt2)
            case Expr.Call(callee, targs, args):
                return self.check_call(callee, targs, args, span)

    def check_call(mut self, callee: String, targs: List[TemplateArg], args: List[Expr], span: Span) raises WgslError -> Type:
        var arg_tys = List[Type]()
        for a in args:
            arg_tys.append(self.check_expr(a, span))
        if self._find_local_index(callee):
            raise WgslError.at(span, "cannot call shadowed local '" + callee + "' as a function")
        var sig_opt = self.fn_sigs.get(callee)
        if sig_opt:
            var sig = sig_opt.value().copy()
            if len(args) != len(sig.param_tys):
                raise WgslError.at(
                    span,
                    "function '" + callee + "' expects " + String(len(sig.param_tys)) + " arguments, got "
                    + String(len(args)),
                )
            var table = self.scalar_table()
            for idx in range(len(args)):
                var param_ty = sig.param_tys[idx]
                var got_ty = arg_tys[idx]
                if not types_compatible_with_expr_in(param_ty, got_ty, args[idx], table):
                    raise WgslError.at(
                        span,
                        "argument " + String(idx + 1) + " of '" + callee + "' type mismatch: expected "
                        + debug_type(param_ty) + ", got " + debug_type(got_ty),
                    )
                var expected_ms = sig.param_ms[idx]
                if expected_ms != self.expr_is_ms_tex(args[idx]):
                    var kind = "non-multisampled"
                    if expected_ms:
                        kind = "multisampled"
                    raise WgslError.at(
                        span,
                        "argument " + String(idx + 1) + " of '" + callee + "' type mismatch: expected " + kind + " texture",
                    )
            self.called_fns.append(sig.index)
            return sig.ret_ty.copy()
        var sl = self.ctx.structs.get(callee)
        if sl:
            validate_struct_ctor_args(callee, sl.value(), args, arg_tys, self.scalar_table(), span)
            return Type.Struct(callee)
        var resolved = self.resolve_builtin_or_ctor(callee, targs, args, arg_tys, span)
        if resolved:
            return resolved.value()
        raise WgslError.at(span, "unknown function or type '" + callee + "'")

    def resolve_builtin_or_ctor(
        mut self,
        callee: String,
        targs: List[TemplateArg],
        args: List[Expr],
        arg_tys: List[Type],
        span: Span,
    ) raises WgslError -> Optional[Type]:
        var table = self.scalar_table()
        var first_ty: Optional[Type] = None
        var array_ty: Optional[Type] = None
        var wants_first = callee == "vec2" or callee == "vec3" or callee == "vec4" or callee == "bitcast"
        if parse_mat_dims(callee):
            wants_first = True
        if len(targs) > 0 and wants_first:
            match targs[0]:
                case TemplateArg.TypeArg(te):
                    first_ty = resolve_type(self.ctx, te, span)
                case _:
                    pass
        if len(targs) > 0 and callee == "array":
            array_ty = resolve_type(self.ctx, TypeExpr.Template("array", targs.copy()), span)
        var ctor = resolve_type_ctor(
            callee, targs, args, arg_tys, table, self.ctx.aliases.copy(), self.ctx.structs.copy(),
            first_ty, array_ty, span,
        )
        if ctor:
            return ctor.value()
        var arg_ms = List[Bool]()
        for a in args:
            arg_ms.append(self.expr_is_ms_tex(a))
        var tex = resolve_texture_builtin_return(callee, args, arg_tys, arg_ms, span)
        if tex:
            return tex.value()
        var std = resolve_std_builtin_return(callee, args, arg_tys, table, span)
        if std:
            return std.value()
        var resolved = resolve_math_or_derivative_builtin(callee, args, arg_tys, table, self.abs_table(), span)
        if not resolved:
            return None
        if is_derivative_builtin(callee):
            if self.stage:
                var st = self.stage.value()
                if st == WgslStage.Vertex or st == WgslStage.Compute:
                    raise WgslError.at(span, "`" + callee + "` is only valid in fragment shaders")
            else:
                if not self.first_deriv:
                    self.first_deriv = (callee, span)
        return resolved.value()


def _dict_without(d: Dict[String, ConstValue], name: String) -> Dict[String, ConstValue]:
    var out = Dict[String, ConstValue]()
    for entry in d.items():
        if entry.key != name:
            out[entry.key] = entry.value
    return out^
