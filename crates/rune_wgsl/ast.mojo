# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/ast.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact WGSL abstract syntax tree produced by the parser and consumed by check, msl, hlsl, spv.

Box<T> is ArcPointer[T] (shared, never mutated after construction). Vec<T> is List[T].
Upstream's explicit AstWork stack is replaced by recursion: the visit order is the same
pre-order (children in the order the stack popped them). The `&mut dyn FnMut` callback becomes
CallWalk, which records every reported callee and stops once the target name is seen.
Enum variants with named fields take the same fields positionally, in the order shown in comments."""

from std.memory import ArcPointer
from rune_wgsl.lexer import Span


@fieldwise_init
struct Module(Copyable, Movable):
    var enables: List[String]
    var aliases: List[AliasDecl]
    var structs: List[StructDecl]
    var consts: List[ConstDecl]
    var overrides: List[OverrideDecl]
    var globals: List[GlobalVarDecl]
    var functions: List[FnDecl]


@fieldwise_init
struct Attribute(Copyable, Movable):
    var name: String
    var args: List[AttrArg]
    var span: Span


union AttrArg(Copyable):
    case IdentArg(String)
    case ExprArg(Expr)


@fieldwise_init
struct AliasDecl(Copyable, Movable):
    var name: String
    var ty: TypeExpr
    var span: Span


@fieldwise_init
struct StructField(Copyable, Movable):
    var attrs: List[Attribute]
    var name: String
    var ty: TypeExpr
    var span: Span


@fieldwise_init
struct StructDecl(Copyable, Movable):
    var name: String
    var fields: List[StructField]
    var span: Span


@fieldwise_init
struct ConstDecl(Copyable, Movable):
    var name: String
    var ty: Optional[TypeExpr]
    var init: Expr
    var span: Span


@fieldwise_init
struct OverrideDecl(Copyable, Movable):
    var attrs: List[Attribute]
    var name: String
    var ty: Optional[TypeExpr]
    var init: Optional[Expr]
    var span: Span


enum AddressSpace(Copyable, ImplicitlyCopyable, Equatable):
    case Function
    case Private
    case Workgroup
    case Uniform
    case Storage
    case Immediate
    case Handle


enum AccessMode(Copyable, ImplicitlyCopyable, Equatable):
    case Read
    case Write
    case ReadWrite


@fieldwise_init
struct GlobalVarDecl(Copyable, Movable):
    var attrs: List[Attribute]
    var space: AddressSpace
    var access: Optional[AccessMode]
    var name: String
    var ty: Optional[TypeExpr]
    var init: Optional[Expr]
    var span: Span


@fieldwise_init
struct FnParam(Copyable, Movable):
    var attrs: List[Attribute]
    var name: String
    var ty: TypeExpr
    var span: Span


@fieldwise_init
struct FnDecl(Copyable, Movable):
    var attrs: List[Attribute]
    var name: String
    var params: List[FnParam]
    var return_attrs: List[Attribute]
    var return_ty: Optional[TypeExpr]
    var body: List[Stmt]
    var span: Span


union TypeExpr(Copyable):
    case Named(String)
    case Template(String, List[TemplateArg])  # name, args


union TemplateArg(Copyable):
    case TypeArg(TypeExpr)
    case ExprArg(Expr)


@fieldwise_init
struct SwitchCase(Copyable, Movable):
    var selectors: List[Expr]
    var is_default: Bool
    var body: List[Stmt]


union Stmt(Copyable):
    case Block(List[Stmt])
    case Let(String, Optional[TypeExpr], Expr, Span)  # name, ty, init, span
    case Const(String, Optional[TypeExpr], Expr, Span)  # name, ty, init, span
    case Var(String, Optional[TypeExpr], Optional[Expr], Span)  # name, ty, init, span
    case Assign(Expr, AssignOp, Expr, Span)  # lhs, op, rhs, span
    case PhonyAssign(Expr, Span)  # rhs, span
    case IncrDecr(Expr, Bool, Span)  # lhs, incr, span
    case Return(Optional[Expr], Span)  # value, span
    case If(Expr, List[Stmt], Optional[List[Stmt]], Span)  # cond, then_body, else_body, span
    case For(Optional[ArcPointer[Stmt]], Optional[Expr], Optional[ArcPointer[Stmt]], List[Stmt], Span)
    # init, cond, update, body, span
    case While(Expr, List[Stmt], Span)  # cond, body, span
    case Loop(List[Stmt], Optional[List[Stmt]], Span)  # body, continuing, span
    case Switch(Expr, List[SwitchCase], Span)  # selector, cases, span
    case Break(Span)
    case Continue(Span)
    case Discard(Span)
    case ExprStmt(Expr)


enum AssignOp(Copyable, ImplicitlyCopyable, Equatable):
    case Assign
    case Add
    case Sub
    case Mul
    case Div
    case Mod
    case BitAnd
    case BitOr
    case BitXor
    case Shl
    case Shr


enum UnOp(Copyable, ImplicitlyCopyable, Equatable):
    case Neg
    case Not
    case BitNot
    case AddrOf
    case Deref


enum BinOp(Copyable, ImplicitlyCopyable, Equatable):
    case Add
    case Sub
    case Mul
    case Div
    case Mod
    case BitAnd
    case BitOr
    case BitXor
    case Shl
    case Shr
    case Eq
    case Ne
    case Lt
    case Le
    case Gt
    case Ge
    case LogAnd
    case LogOr


union Literal(Copyable):
    case Bool(Bool)
    case Int(Int, Optional[String])  # value, suffix char
    case Float(Float64, Optional[String])  # value, suffix char


union Expr(Copyable):
    case Lit(Literal)
    case Ident(String)
    case Unary(UnOp, ArcPointer[Expr])  # op, expr
    case Binary(BinOp, ArcPointer[Expr], ArcPointer[Expr])  # op, left, right
    case Member(ArcPointer[Expr], String)  # base, field
    case Index(ArcPointer[Expr], ArcPointer[Expr])  # base, index
    case Call(String, List[TemplateArg], List[Expr])  # callee, template_args, args


struct CallWalk(Movable):
    """State for the call walk, replacing upstream's on_call callback and fn_div_mod tuple.

    seen: every callee reported while calls_done is false, in visit order.
    target: on_call returns true for this callee (empty string never matches).
    dm_on: whether fn-body `/`, `/=` (dm_div) and `%`, `%=` (dm_mod) are tracked."""

    var seen: List[String]
    var target: String
    var calls_done: Bool
    var dm_on: Bool
    var dm_div: Bool
    var dm_mod: Bool

    def __init__(out self, target: String, dm_on: Bool):
        self.seen = List[String]()
        self.target = target
        self.calls_done = False
        self.dm_on = dm_on
        self.dm_div = False
        self.dm_mod = False


def _call(callee: String, mut w: CallWalk) -> Bool:
    """Reports one callee. Returns True to stop the whole walk."""
    if not w.calls_done:
        w.seen.append(callee)
        if callee == w.target:
            w.calls_done = True
            if not w.dm_on or (w.dm_div and w.dm_mod):
                return True
    return False


def _dm_done(w: CallWalk) -> Bool:
    """True once the early exit condition on div/mod flags holds."""
    return w.calls_done and w.dm_on and w.dm_div and w.dm_mod


def _walk_type(ty: TypeExpr, mut w: CallWalk) -> Bool:
    match ty:
        case TypeExpr.Named(_):
            return False
        case TypeExpr.Template(_, args):
            for a in args:
                if _walk_targ(a, w):
                    return True
            return False


def _walk_targ(arg: TemplateArg, mut w: CallWalk) -> Bool:
    match arg:
        case TemplateArg.TypeArg(ty):
            return _walk_type(ty, w)
        case TemplateArg.ExprArg(e):
            return _walk_expr(e, False, w)


def _walk_attr_args(attrs: List[Attribute], mut w: CallWalk) -> Bool:
    for attr in attrs:
        for arg in attr.args:
            match arg:
                case AttrArg.IdentArg(_):
                    pass
                case AttrArg.ExprArg(e):
                    if _walk_expr(e, False, w):
                        return True
    return False


def _walk_expr(e: Expr, in_fn: Bool, mut w: CallWalk) -> Bool:
    """in_fn: function-body value position (div/mod tracked). Otherwise calls only."""
    match e:
        case Expr.Lit(_):
            return False
        case Expr.Ident(_):
            return False
        case Expr.Unary(_, inner):
            return _walk_expr(inner[], in_fn, w)
        case Expr.Member(base, _):
            return _walk_expr(base[], in_fn, w)
        case Expr.Binary(op, left, right):
            if in_fn and w.dm_on:
                if op == BinOp.Div:
                    w.dm_div = True
                elif op == BinOp.Mod:
                    w.dm_mod = True
                if _dm_done(w):
                    return True
            if _walk_expr(left[], in_fn, w):
                return True
            return _walk_expr(right[], in_fn, w)
        case Expr.Index(base, index):
            if _walk_expr(base[], in_fn, w):
                return True
            return _walk_expr(index[], in_fn, w)
        case Expr.Call(callee, template_args, args):
            if _call(callee, w):
                return True
            for t in template_args:
                if _walk_targ(t, w):
                    return True
            for a in args:
                if _walk_expr(a, in_fn, w):
                    return True
            return False


def _walk_stmts(stmts: List[Stmt], mut w: CallWalk) -> Bool:
    for s in stmts:
        if _walk_stmt(s, w):
            return True
    return False


def _walk_stmt(s: Stmt, mut w: CallWalk) -> Bool:
    match s:
        case Stmt.Block(body):
            return _walk_stmts(body, w)
        case Stmt.Let(_, ty, init, _):
            if ty:
                if _walk_type(ty.value(), w):
                    return True
            return _walk_expr(init, True, w)
        case Stmt.Const(_, ty, init, _):
            if ty:
                if _walk_type(ty.value(), w):
                    return True
            return _walk_expr(init, True, w)
        case Stmt.Var(_, ty, init, _):
            if ty:
                if _walk_type(ty.value(), w):
                    return True
            if init:
                return _walk_expr(init.value(), True, w)
            return False
        case Stmt.Assign(lhs, op, rhs, _):
            if w.dm_on:
                if op == AssignOp.Div:
                    w.dm_div = True
                elif op == AssignOp.Mod:
                    w.dm_mod = True
                if _dm_done(w):
                    return True
            if _walk_expr(lhs, True, w):
                return True
            return _walk_expr(rhs, True, w)
        case Stmt.PhonyAssign(rhs, _):
            return _walk_expr(rhs, True, w)
        case Stmt.IncrDecr(lhs, _, _):
            return _walk_expr(lhs, True, w)
        case Stmt.Return(value, _):
            if value:
                return _walk_expr(value.value(), True, w)
            return False
        case Stmt.If(cond, then_body, else_body, _):
            if _walk_expr(cond, True, w):
                return True
            if _walk_stmts(then_body, w):
                return True
            if else_body:
                return _walk_stmts(else_body.value(), w)
            return False
        case Stmt.For(init, cond, update, body, _):
            if init:
                if _walk_stmt(init.value()[], w):
                    return True
            if cond:
                if _walk_expr(cond.value(), True, w):
                    return True
            if update:
                if _walk_stmt(update.value()[], w):
                    return True
            return _walk_stmts(body, w)
        case Stmt.While(cond, body, _):
            if _walk_expr(cond, True, w):
                return True
            return _walk_stmts(body, w)
        case Stmt.Loop(body, continuing, _):
            if _walk_stmts(body, w):
                return True
            if continuing:
                return _walk_stmts(continuing.value(), w)
            return False
        case Stmt.Switch(selector, cases, _):
            if _walk_expr(selector, True, w):
                return True
            for sc in cases:
                for sel in sc.selectors:
                    if _walk_expr(sel, False, w):
                        return True
                if _walk_stmts(sc.body, w):
                    return True
            return False
        case Stmt.Break(_):
            return False
        case Stmt.Continue(_):
            return False
        case Stmt.Discard(_):
            return False
        case Stmt.ExprStmt(e):
            return _walk_expr(e, True, w)


def visit_module_calls(module: Module, mut w: CallWalk) -> Bool:
    """Walks `module` in upstream's order: aliases, structs, consts, overrides, globals, functions.
    Returns True on early exit, otherwise w.calls_done."""
    if _visit_module(module, w):
        return True
    return w.calls_done


def _visit_module(module: Module, mut w: CallWalk) -> Bool:
    for a in module.aliases:
        if _walk_type(a.ty, w):
            return True
    for s in module.structs:
        for field in s.fields:
            if _walk_attr_args(field.attrs, w):
                return True
            if _walk_type(field.ty, w):
                return True
    for c in module.consts:
        if c.ty:
            if _walk_type(c.ty.value(), w):
                return True
        if _walk_expr(c.init, False, w):
            return True
    for o in module.overrides:
        if _walk_attr_args(o.attrs, w):
            return True
        if o.ty:
            if _walk_type(o.ty.value(), w):
                return True
        if o.init:
            if _walk_expr(o.init.value(), False, w):
                return True
    for g in module.globals:
        if _walk_attr_args(g.attrs, w):
            return True
        if g.ty:
            if _walk_type(g.ty.value(), w):
                return True
        if g.init:
            if _walk_expr(g.init.value(), False, w):
                return True
    for f in module.functions:
        if _walk_attr_args(f.attrs, w):
            return True
        for p in f.params:
            if _walk_attr_args(p.attrs, w):
                return True
            if _walk_type(p.ty, w):
                return True
        if _walk_attr_args(f.return_attrs, w):
            return True
        if f.return_ty:
            if _walk_type(f.return_ty.value(), w):
                return True
        if _walk_stmts(f.body, w):
            return True
    return False


def module_calls_builtin(module: Module, callee: String) -> Bool:
    """True if any expression in `module` (including template and attribute arguments) calls `callee`."""
    var w = CallWalk(callee, False)
    return visit_module_calls(module, w)


def is_entry_point_fn(f: FnDecl) -> Bool:
    """True if `f` carries a @vertex, @fragment, or @compute attribute."""
    for a in f.attrs:
        if a.name == "vertex" or a.name == "fragment" or a.name == "compute":
            return True
    return False


def collect_fn_calls(stmts: List[Stmt]) -> List[String]:
    """Every callee identifier inside `stmts`, in left-to-right pre-order."""
    var w = CallWalk("", False)
    _ = _walk_stmts(stmts, w)
    return w.seen.copy()


def topo_sorted_helpers(functions: List[FnDecl]) -> List[Int]:
    """Indices of non-entry helper functions, ordered so every callee precedes every caller,
    keeping declaration order for independent functions (terminates on cycles)."""
    var by_name = Dict[String, Int]()
    for i in range(len(functions)):
        if not is_entry_point_fn(functions[i]):
            by_name[functions[i].name] = i
    var visited = Dict[String, Bool]()
    var order = List[Int]()
    # (function index, done); done entries emit the function after its callees.
    var stack = List[Tuple[Int, Bool]]()
    for fi in range(len(functions)):
        if is_entry_point_fn(functions[fi]) or functions[fi].name in visited:
            continue
        stack.append((fi, False))
        while len(stack) > 0:
            var item = stack.pop()
            var cur = item[0]
            if item[1]:
                order.append(cur)
                continue
            if functions[cur].name in visited:
                continue
            visited[functions[cur].name] = True
            stack.append((cur, True))
            var calls = collect_fn_calls(functions[cur].body)
            var k = len(calls) - 1
            while k >= 0:
                var callee = calls[k]
                var dep = by_name.get(callee, -1)
                if dep >= 0 and callee not in visited:
                    stack.append((dep, False))
                k -= 1
    return order^
