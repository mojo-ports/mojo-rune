# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/ast.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_wgsl.ast import (
    AddressSpace,
    Attribute,
    AttrArg,
    AliasDecl,
    AssignOp,
    BinOp,
    CallWalk,
    ConstDecl,
    Expr,
    FnDecl,
    FnParam,
    GlobalVarDecl,
    Literal,
    Module,
    OverrideDecl,
    StructDecl,
    Stmt,
    SwitchCase,
    TemplateArg,
    TypeExpr,
    module_calls_builtin,
    visit_module_calls,
)
from rune_wgsl.lexer import Span


def int_lit(v: Int) -> Expr:
    return Expr.Lit(Literal.Int(v, None))


def bin(op: BinOp) -> Expr:
    return Expr.Binary(op, ArcPointer(int_lit(8)), ArcPointer(int_lit(2)))


def call(name: String, var template_args: List[TemplateArg], var args: List[Expr]) -> Expr:
    return Expr.Call(name, template_args^, args^)


def no_targs() -> List[TemplateArg]:
    return List[TemplateArg]()


def no_args() -> List[Expr]:
    return List[Expr]()


def one_arg(var e: Expr) -> List[Expr]:
    var out = List[Expr]()
    out.append(e^)
    return out^


def two_args(var a: Expr, var b: Expr) -> List[Expr]:
    var out = List[Expr]()
    out.append(a^)
    out.append(b^)
    return out^


def arr_ty(var len_expr: Expr) -> TypeExpr:
    var args = List[TemplateArg]()
    args.append(TemplateArg.TypeArg(TypeExpr.Named("f32")))
    args.append(TemplateArg.ExprArg(len_expr^))
    return TypeExpr.Template("array", args^)


def no_attrs() -> List[Attribute]:
    return List[Attribute]()


def attr_div(name: String, span: Span) -> Attribute:
    var args = List[AttrArg]()
    var div_mod = two_args(bin(BinOp.Div), bin(BinOp.Mod))
    args.append(AttrArg.ExprArg(call(name, no_targs(), div_mod^)))
    return Attribute("workgroup_size", args^, span)


def test_visit_module_calls_tracks_only_fn_body_div_mod_and_keeps_excluded_calls() raises:
    var span = Span()
    var attrs_f = List[Attribute]()
    attrs_f.append(attr_div("f_attr", span))
    var attrs_o = List[Attribute]()
    attrs_o.append(attr_div("o_attr", span))

    var consts = List[ConstDecl]()
    consts.append(
        ConstDecl(
            "C",
            Optional(arr_ty(bin(BinOp.Div))),
            call("c_call", no_targs(), two_args(bin(BinOp.Div), bin(BinOp.Mod))),
            span,
        )
    )
    var overrides = List[OverrideDecl]()
    overrides.append(OverrideDecl(attrs_o^, "O", None, Optional(bin(BinOp.Mod)), span))
    var globals = List[GlobalVarDecl]()
    globals.append(
        GlobalVarDecl(
            no_attrs(),
            AddressSpace.Private,
            None,
            "g",
            Optional(arr_ty(bin(BinOp.Div))),
            Optional(bin(BinOp.Mod)),
            span,
        )
    )

    var params = List[FnParam]()
    params.append(FnParam(no_attrs(), "p", arr_ty(bin(BinOp.Div)), span))

    var outer_targs = List[TemplateArg]()
    outer_targs.append(TemplateArg.ExprArg(call("targ_call", no_targs(), one_arg(bin(BinOp.Mod)))))
    var body = List[Stmt]()
    body.append(
        Stmt.Let(
            "x",
            Optional(arr_ty(call("let_ty_call", no_targs(), one_arg(bin(BinOp.Div))))),
            call("outer", outer_targs^, one_arg(int_lit(1))),
            span,
        )
    )
    var cases = List[SwitchCase]()
    cases.append(
        SwitchCase(
            one_arg(call("case_call", no_targs(), two_args(bin(BinOp.Div), bin(BinOp.Mod)))),
            False,
            List[Stmt](),
        )
    )
    body.append(Stmt.Switch(int_lit(0), cases^, span))

    var functions = List[FnDecl]()
    functions.append(
        FnDecl(
            attrs_f^,
            "f",
            params^,
            no_attrs(),
            Optional(arr_ty(bin(BinOp.Mod))),
            body^,
            span,
        )
    )

    var excluded = Module(
        List[String](),
        List[AliasDecl](),
        List[StructDecl](),
        consts^,
        overrides^,
        globals^,
        functions^,
    )
    var w = CallWalk("", True)
    assert_false(visit_module_calls(excluded, w))
    assert_false(w.dm_div)
    assert_false(w.dm_mod)
    assert_equal(
        ",".join(w.seen),
        "c_call,o_attr,f_attr,let_ty_call,outer,targ_call,case_call",
    )


def test_visit_module_calls_early_exit_waits_for_fn_div_mod() raises:
    var span = Span()
    var body = List[Stmt]()
    body.append(Stmt.ExprStmt(call("first", no_targs(), no_args())))
    body.append(Stmt.Assign(Expr.Ident("a"), AssignOp.Div, int_lit(2), span))
    body.append(Stmt.ExprStmt(call("middle", no_targs(), no_args())))
    body.append(Stmt.Switch(bin(BinOp.Mod), List[SwitchCase](), span))
    body.append(Stmt.ExprStmt(call("after", no_targs(), no_args())))
    var functions = List[FnDecl]()
    functions.append(FnDecl(no_attrs(), "f", List[FnParam](), no_attrs(), None, body^, span))
    var module = Module(
        List[String](),
        List[AliasDecl](),
        List[StructDecl](),
        List[ConstDecl](),
        List[OverrideDecl](),
        List[GlobalVarDecl](),
        functions^,
    )
    var w = CallWalk("first", True)
    assert_true(visit_module_calls(module, w))
    assert_true(w.dm_div)
    assert_true(w.dm_mod)
    assert_equal(len(w.seen), 1)
    assert_equal(w.seen[0], "first")
    assert_true(module_calls_builtin(module, "after"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
