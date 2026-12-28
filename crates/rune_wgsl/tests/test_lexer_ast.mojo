# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/lexer_ast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lexer line-ending and AST helper-order tests that map onto the Mojo API.

Not ported yet:
- deep_helper_call_chain_sorts_and_compiles_to_spv_without_stack_overflow: compile_to_spv
  (SPIR-V backend) is not ported; the topo_sorted_helpers part is not run separately.
"""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, TestSuite

from rune_wgsl.ast import (
    AssignOp,
    BinOp,
    Expr,
    Literal,
    SwitchCase,
    Stmt,
    TemplateArg,
    TypeExpr,
    UnOp,
    collect_fn_calls,
    topo_sorted_helpers,
)
from rune_wgsl.lexer import Span, TokenKind, tokenize
from rune_wgsl.parser.mod import parse_module


def test_bare_cr_terminates_line_comments_and_tracks_lines_and_utf8_comment_columns() raises:
    var toks = tokenize(String("// note\rfn f() {}"))
    assert_equal(toks[0].text, "fn")
    assert_equal(toks[0].span.line, 2)
    assert_equal(toks[0].span.col, 1)
    assert_equal(toks[1].text, "f")
    assert_equal(toks[1].span.col, 4)
    assert_true(toks[len(toks) - 1].kind == TokenKind.Eof)
    assert_equal(toks[len(toks) - 1].span.line, 2)
    assert_equal(toks[len(toks) - 1].span.col, 10)

    var crlf = tokenize(String("// café\r\nx"))
    assert_equal(crlf[0].text, "x")
    assert_equal(crlf[0].span.line, 2)
    assert_equal(crlf[0].span.col, 1)

    var nested = tokenize(String("/* a\rb\r\n/* c\rd */ e */ x"))
    assert_equal(nested[0].text, "x")
    assert_equal(nested[0].span.line, 4)
    assert_equal(nested[0].span.col, 11)

    var block_utf8 = tokenize(String("/* café 🚀 */ x"))
    assert_equal(block_utf8[0].text, "x")
    assert_equal(block_utf8[0].span.line, 1)
    assert_equal(block_utf8[0].span.col, 14)

    var line_utf8 = tokenize(String("// café 🚀"))
    assert_true(line_utf8[0].kind == TokenKind.Eof)
    assert_equal(line_utf8[0].span.line, 1)
    assert_equal(line_utf8[0].span.col, 10)


def call(name: String, var targs: List[TemplateArg], var args: List[Expr]) -> Expr:
    return Expr.Call(name, targs^, args^)


def no_args() -> List[Expr]:
    return List[Expr]()


def no_targs() -> List[TemplateArg]:
    return List[TemplateArg]()


def array_ty_with_call(name: String) -> TypeExpr:
    var args = List[TemplateArg]()
    args.append(TemplateArg.TypeArg(TypeExpr.Named("f32")))
    args.append(TemplateArg.ExprArg(call(name, no_targs(), no_args())))
    return TypeExpr.Template("array", args^)


def block(var stmts: List[Stmt]) -> List[Stmt]:
    return stmts^


def one(var s: Stmt) -> List[Stmt]:
    var out = List[Stmt]()
    out.append(s^)
    return out^


def expr_stmt(var e: Expr) -> Stmt:
    return Stmt.ExprStmt(e^)


def test_iterative_ast_walkers_preserve_order_and_inspect_template_args() raises:
    var span = Span()
    var stmts = List[Stmt]()

    # let a: array<f32, c02_ty_len()> with nested array<f32, c01()> in the type.
    var let_ty_args = List[TemplateArg]()
    let_ty_args.append(TemplateArg.TypeArg(array_ty_with_call("c01_ty_nested")))
    let_ty_args.append(TemplateArg.ExprArg(call("c02_ty_len", no_targs(), no_args())))
    var init_targs = List[TemplateArg]()
    init_targs.append(TemplateArg.TypeArg(array_ty_with_call("c04_targ_ty")))
    init_targs.append(TemplateArg.ExprArg(call("c05_targ_expr", no_targs(), no_args())))
    var init_args = List[Expr]()
    init_args.append(Expr.Unary(UnOp.Neg, ArcPointer(call("c06_arg0_un", no_targs(), no_args()))))
    init_args.append(
        Expr.Binary(
            BinOp.Add,
            ArcPointer(call("c07_arg1_l", no_targs(), no_args())),
            ArcPointer(call("c08_arg1_r", no_targs(), no_args())),
        )
    )
    stmts.append(
        Stmt.Let(
            "a",
            Optional(TypeExpr.Template("array", let_ty_args^)),
            call("c03_outer", init_targs^, init_args^),
            span,
        )
    )
    stmts.append(
        Stmt.Const(
            "b",
            Optional(array_ty_with_call("c09_const_ty")),
            Expr.Member(ArcPointer(call("c10_const_mem", no_targs(), no_args())), "x"),
            span,
        )
    )
    stmts.append(
        Stmt.Var(
            "c",
            Optional(array_ty_with_call("c11_var_ty")),
            Optional(
                Expr.Index(
                    ArcPointer(call("c12_idx_base", no_targs(), no_args())),
                    ArcPointer(call("c13_idx_off", no_targs(), no_args())),
                )
            ),
            span,
        )
    )
    stmts.append(
        Stmt.Assign(
            call("c14_assign_l", no_targs(), no_args()),
            AssignOp.Assign,
            call("c15_assign_r", no_targs(), no_args()),
            span,
        )
    )
    stmts.append(Stmt.PhonyAssign(call("c16_phony", no_targs(), no_args()), span))
    stmts.append(Stmt.IncrDecr(call("c17_incr", no_targs(), no_args()), True, span))

    var blk = List[Stmt]()
    blk.append(Stmt.Break(span))
    blk.append(Stmt.Continue(span))
    blk.append(Stmt.Discard(span))
    blk.append(expr_stmt(Expr.Ident("not_a_call")))
    blk.append(expr_stmt(Expr.Lit(Literal.Int(1, None))))
    blk.append(expr_stmt(call("c18_blk", no_targs(), no_args())))
    stmts.append(Stmt.Block(blk^))

    stmts.append(
        Stmt.If(
            call("c19_if_c", no_targs(), no_args()),
            one(expr_stmt(call("c20_if_t", no_targs(), no_args()))),
            Optional(one(expr_stmt(call("c21_if_e", no_targs(), no_args())))),
            span,
        )
    )
    stmts.append(
        Stmt.For(
            Optional(ArcPointer(expr_stmt(call("c22_for_i", no_targs(), no_args())))),
            Optional(call("c23_for_c", no_targs(), no_args())),
            Optional(ArcPointer(expr_stmt(call("c24_for_u", no_targs(), no_args())))),
            one(expr_stmt(call("c25_for_b", no_targs(), no_args()))),
            span,
        )
    )
    stmts.append(
        Stmt.While(
            call("c26_while_c", no_targs(), no_args()),
            one(expr_stmt(call("c27_while_b", no_targs(), no_args()))),
            span,
        )
    )
    stmts.append(
        Stmt.Loop(
            one(expr_stmt(call("c28_loop_b", no_targs(), no_args()))),
            Optional(one(expr_stmt(call("c29_loop_cont", no_targs(), no_args())))),
            span,
        )
    )

    var sel0 = List[Expr]()
    sel0.append(call("c31_case0_s0", no_targs(), no_args()))
    sel0.append(call("c32_case0_s1", no_targs(), no_args()))
    var cases = List[SwitchCase]()
    cases.append(
        SwitchCase(sel0^, False, one(expr_stmt(call("c33_case0_b", no_targs(), no_args()))))
    )
    cases.append(
        SwitchCase(
            List[Expr](),
            True,
            one(Stmt.Return(Optional(call("c34_case1_ret", no_targs(), no_args())), span)),
        )
    )
    stmts.append(
        Stmt.Switch(call("c30_sw_sel", no_targs(), no_args()), cases^, span)
    )

    var calls = collect_fn_calls(stmts)
    var want: List[String] = [
        "c01_ty_nested", "c02_ty_len", "c03_outer", "c04_targ_ty", "c05_targ_expr",
        "c06_arg0_un", "c07_arg1_l", "c08_arg1_r", "c09_const_ty", "c10_const_mem",
        "c11_var_ty", "c12_idx_base", "c13_idx_off", "c14_assign_l", "c15_assign_r",
        "c16_phony", "c17_incr", "c18_blk", "c19_if_c", "c20_if_t", "c21_if_e",
        "c22_for_i", "c23_for_c", "c24_for_u", "c25_for_b", "c26_while_c",
        "c27_while_b", "c28_loop_b", "c29_loop_cont", "c30_sw_sel", "c31_case0_s0",
        "c32_case0_s1", "c33_case0_b", "c34_case1_ret",
    ]
    assert_equal(len(calls), len(want))
    for i in range(len(want)):
        assert_equal(calls[i], want[i])


def test_cyclic_helpers_terminate_and_each_is_emitted_once() raises:
    var cyclic = parse_module(String("fn a() { b(); } fn b() { a(); } fn s() { s(); }"))
    var order = topo_sorted_helpers(cyclic.functions)
    assert_equal(len(order), 3)
    var names = List[String]()
    for i in range(len(order)):
        names.append(cyclic.functions[order[i]].name)
    for want in ["a", "b", "s"]:
        var count = 0
        for n in names:
            if n == want:
                count += 1
        assert_equal(count, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
