# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/parser/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, TestSuite

from rune_wgsl.ast import BinOp, Expr, Literal, Stmt, TemplateArg, TypeExpr
from rune_wgsl.parser.mod import MAX_PARSE_DEPTH, parse_module


def op_name(op: BinOp) -> String:
    if op == BinOp.Add:
        return "+"
    if op == BinOp.Sub:
        return "-"
    if op == BinOp.Mul:
        return "*"
    if op == BinOp.Div:
        return "/"
    if op == BinOp.Mod:
        return "%"
    if op == BinOp.BitAnd:
        return "&"
    if op == BinOp.BitOr:
        return "|"
    if op == BinOp.BitXor:
        return "^"
    if op == BinOp.Shl:
        return "<<"
    if op == BinOp.Shr:
        return ">>"
    if op == BinOp.Eq:
        return "=="
    if op == BinOp.Ne:
        return "!="
    if op == BinOp.Lt:
        return "<"
    if op == BinOp.Le:
        return "<="
    if op == BinOp.Gt:
        return ">"
    if op == BinOp.Ge:
        return ">="
    if op == BinOp.LogAnd:
        return "&&"
    return "||"


def show_type(ty: TypeExpr) -> String:
    """S-expression text used to compare trees (Expr is not Equatable)."""
    match ty:
        case TypeExpr.Named(name):
            return name
        case TypeExpr.Template(name, args):
            return name + "<" + show_targs(args) + ">"


def show_targs(args: List[TemplateArg]) -> String:
    var out = String("")
    for i in range(len(args)):
        if i > 0:
            out += ", "
        out += show_targ(args[i].copy())
    return out


def show_targ(arg: TemplateArg) -> String:
    match arg:
        case TemplateArg.TypeArg(ty):
            return show_type(ty)
        case TemplateArg.ExprArg(e):
            return show_expr(e)


def show_lit(lit: Literal) -> String:
    match lit:
        case Literal.Bool(b):
            return "true" if b else "false"
        case Literal.Int(v, suffix):
            return String(v) + (suffix.value() if suffix else "")
        case Literal.Float(v, suffix):
            return String(v) + (suffix.value() if suffix else "")


def show_expr(e: Expr) -> String:
    match e:
        case Expr.Lit(lit):
            return show_lit(lit)
        case Expr.Ident(name):
            return name
        case Expr.Unary(_, inner):
            return "(unary " + show_expr(inner[]) + ")"
        case Expr.Binary(op, left, right):
            return "(" + op_name(op) + " " + show_expr(left[]) + " " + show_expr(right[]) + ")"
        case Expr.Member(base, field):
            return "(. " + show_expr(base[]) + " " + field + ")"
        case Expr.Index(base, index):
            return "([] " + show_expr(base[]) + " " + show_expr(index[]) + ")"
        case Expr.Call(callee, template_args, args):
            var arg_text = String("")
            for i in range(len(args)):
                if i > 0:
                    arg_text += ", "
                arg_text += show_expr(args[i].copy())
            return "(call " + callee + " [" + show_targs(template_args) + "] [" + arg_text + "])"


def parse_let_init(expr_src: String) raises -> Expr:
    var src = "fn f() { let x = " + expr_src + "; }"
    var module = parse_module(src)
    assert_equal(len(module.functions), 1)
    assert_equal(len(module.functions[0].body), 1)
    var stmt = module.functions[0].body[0].copy()
    match stmt:
        case Stmt.Let(_, _, init, _):
            return init.copy()
        case _:
            pass
    raise Error("expected Stmt.Let for " + expr_src)


def _str_len(s: String) -> Int:
    return s.byte_length()


def parse_error(src: String) -> String:
    """Returns the error message, or an empty string when the source parses."""
    try:
        _ = parse_module(src)
    except e:
        return e.message
    return ""


def assert_let_shows(expr_src: String, expected: String) raises:
    assert_equal(show_expr(parse_let_init(expr_src)), expected)


def test_deep_left_binary_member_and_index_chains_fail_cleanly_without_stack_overflow() raises:
    var depth_limit = String(MAX_PARSE_DEPTH)

    var deep_add = String("fn f() { let x = 1")
    for _ in range(5000):
        deep_add += " + 1"
    deep_add += "; }"
    var msg = parse_error(deep_add)
    assert_true(_str_len(msg) > 0, "5,000-deep binary chain must fail cleanly")
    assert_true("nesting depth" in msg, msg)
    assert_true(depth_limit in msg, msg)

    var deep_member = String("fn f() { let x = a")
    for _ in range(5000):
        deep_member += ".x"
    deep_member += "; }"
    msg = parse_error(deep_member)
    assert_true("nesting depth" in msg, msg)

    var deep_index = String("fn f() { let x = a")
    for _ in range(5000):
        deep_index += "[0u]"
    deep_index += "; }"
    msg = parse_error(deep_index)
    assert_true("nesting depth" in msg, msg)

    var mixed_member_add = String("fn f() { let x = v")
    for _ in range(100):
        mixed_member_add += ".x"
    for _ in range(100):
        mixed_member_add += " + 1"
    mixed_member_add += "; }"
    msg = parse_error(mixed_member_add)
    assert_true("nesting depth" in msg, msg)

    var mixed_paren_call = String("fn f() { let x = (g(v")
    for _ in range(100):
        mixed_paren_call += ".x"
    mixed_paren_call += "))"
    for _ in range(100):
        mixed_paren_call += " + 1"
    mixed_paren_call += "; }"
    msg = parse_error(mixed_paren_call)
    assert_true("nesting depth" in msg, msg)

    var mixed_template_add = String("fn f() { let x = array<u32, 1")
    for _ in range(90):
        mixed_template_add += " + 1"
    mixed_template_add += ">()"
    for _ in range(90):
        mixed_template_add += " + 1"
    mixed_template_add += "; }"
    msg = parse_error(mixed_template_add)
    assert_true("nesting depth" in msg, msg)

    var mixed_nested_tpl_type = String("fn f() { let x = bitcast<array<u32, 1")
    for _ in range(90):
        mixed_nested_tpl_type += " + 1"
    mixed_nested_tpl_type += ">>(v)"
    for _ in range(90):
        mixed_nested_tpl_type += " + 1"
    mixed_nested_tpl_type += "; }"
    msg = parse_error(mixed_nested_tpl_type)
    assert_true("nesting depth" in msg, msg)

    var deep_tpl_call_len = String("fn f() { let x = ")
    for _ in range(200):
        deep_tpl_call_len += "array<u32, "
    deep_tpl_call_len += "1"
    for _ in range(200):
        deep_tpl_call_len += ">()"
    deep_tpl_call_len += "; }"
    msg = parse_error(deep_tpl_call_len)
    assert_true("nesting depth" in msg, msg)

    var moderate_sum = String("fn f() { let x = 1")
    for _ in range(1, 64):
        moderate_sum += " + 1"
    moderate_sum += "; }"
    assert_true(_str_len(parse_error(moderate_sum)) == 0, "64-term sum must stay within MAX_PARSE_DEPTH")

    var wide_sum = String("fn f() { let x = (1")
    for _ in range(1, 100):
        wide_sum += " + 1"
    wide_sum += ") + (1"
    for _ in range(1, 100):
        wide_sum += " + 1"
    wide_sum += "); }"
    assert_true(
        _str_len(parse_error(wide_sum)) == 0,
        "two independent 100-term sums must stay within MAX_PARSE_DEPTH",
    )


def test_comparisons_followed_by_grouped_gt_do_not_misparse_as_template_calls() raises:
    assert_let_shows("a < b && c > (d)", "(&& (< a b) (> c d))")
    assert_let_shows("a < b || c > (d)", "(|| (< a b) (> c d))")
    assert_let_shows("a < b == c > (d)", "(== (< a b) (> c d))")

    assert_let_shows("vec2 < b && c > (d)", "(&& (< vec2 b) (> c d))")
    assert_let_shows("vec2 < b || c > (d)", "(|| (< vec2 b) (> c d))")
    assert_let_shows("vec2 < b == c > (d)", "(== (< vec2 b) (> c d))")
    assert_let_shows("vec2 < b != c > (d)", "(!= (< vec2 b) (> c d))")

    assert_let_shows("(vec2 < b) > (c)", "(> (< vec2 b) c)")
    assert_let_shows("vec2 < f32 > x", "(> (< vec2 f32) x)")
    assert_let_shows("pair(a < b, c > (d))", "(call pair [] [(< a b), (> c d)])")

    assert_let_shows("bitcast<vec4<u32>>(v)", "(call bitcast [vec4<u32>] [v])")
    assert_let_shows(
        "array<vec2<f32>, (1 + 1)>(p, q)",
        "(call array [vec2<f32>, (+ 1 1)] [p, q])",
    )
    assert_let_shows("array<array<u32, 2>>(a, b)", "(call array [array<u32, 2>] [a, b])")
    assert_let_shows(
        "mat2x2<f32>(1.0, 0.0, 0.0, 1.0)",
        "(call mat2x2 [f32] [1.0, 0.0, 0.0, 1.0])",
    )

    _ = parse_module("fn f() { let x = array<u32, (8 >> 1)>(1u); }")
    _ = parse_module("fn f() { let x = array<array<vec2<f32>>>(); }")


def test_integer_and_float_literal_overflows_are_rejected_at_parse_time() raises:
    assert_let_shows("0u", "0u")
    assert_let_shows("4294967295u", "4294967295u")
    assert_let_shows("0xffffffffu", "4294967295u")
    assert_let_shows("0i", "0i")
    assert_let_shows("2147483647i", "2147483647i")
    assert_let_shows("0x7fffffffi", "2147483647i")
    assert_let_shows("0", "0")
    assert_let_shows("9223372036854775807", "9223372036854775807")
    assert_let_shows("0x7fffffffffffffff", "9223372036854775807")

    var valid: List[String] = [
        "-2147483648",
        "0.0",
        "1e39",
        "1.7976931348623157e308",
        "0.0f",
        "3.4028234e38f",
        "0.0h",
        "65504.0h",
        "-65504.0h",
    ]
    for v in valid:
        _ = parse_module("fn f() { let x = " + v + "; }")

    var invalid: List[String] = [
        "4294967296u",
        "0x100000000u",
        "18446744073709551615u",
        "2147483648i",
        "0x80000000i",
        "4294967295i",
        "9223372036854775808",
        "0x8000000000000000",
        "18446744073709551616",
        "0x",
        "0X",
        "0xu",
        "0xi",
        "1e309",
        "1e309f",
        "3.5e38f",
        "1e39f",
        "65504.5h",
        "65505.0h",
        "1e39h",
        "1e309h",
        "1e",
        "1.0e+",
    ]
    for bad in invalid:
        assert_true(
            _str_len(parse_error("fn f() { let x = " + bad + "; }")) > 0,
            "invalid literal must be rejected: " + bad,
        )


def test_break_if_local_var_address_space_and_const_assert_enforce_wgsl_grammar() raises:
    var valid: List[String] = [
        "fn f() { var i = 0u; loop { continuing { i++; break if i >= 4u; } } }",
        "fn f() { loop { continuing { ; break if true; } } }",
        "fn f() { loop { continuing { loop { break; continuing { break if true; } } break if true; } } }",
        "fn f() { loop { continuing { if (true) { break; } break if true; } } }",
        "fn f() { var x: i32; var<function> y: i32 = 1; var<function> z = 2u; }",
        "requires readonly_and_readwrite_storage_textures; requires a, b,; diagnostic(off, derivative_uniformity); diagnostic(warning, chromium.unreachable_code,); const_assert 1 < 2; const_assert(true);",
        "fn f() { const_assert 1 + 1 == 2; }",
    ]
    for src in valid:
        var msg = parse_error(src)
        assert_true(_str_len(msg) == 0, "valid WGSL rejected: " + src + ": " + msg)

    var invalid: List[String] = [
        "fn f() { break if true; }",
        "fn f() { loop { break if true; } }",
        "fn f() { for (var i = 0; i < 4; i++) { break if true; } }",
        "fn f() { while (true) { break if true; } }",
        "fn f() { loop { continuing { break if true;; } } }",
        "fn f() { loop { continuing { break if true; ; } } }",
        "fn f() { loop { continuing { break if true; var x = 1; } } }",
        "fn f() { loop { continuing { break if true; break if false; } } }",
        "fn f() { loop { continuing { if (true) { break if false; } } } }",
        "fn f() { loop { continuing { if (true) {} else { break if false; } } } }",
        "fn f() { loop { continuing { { break if false; } } } }",
        "fn f() { loop { continuing { for (var i = 0; i < 1; i++) { break if false; } } } }",
        "fn f() { loop { continuing { while (true) { break if false; } } } }",
        "fn f() { loop { continuing { switch (1) { default: { break if false; } } } } }",
        "fn f() { loop { continuing { loop { break if false; } } } }",
        "fn f() { var<uniform> x: i32; }",
        "fn f() { var<storage> x: i32; }",
        "fn f() { var<private> x: i32; }",
        "fn f() { var<workgroup> x: i32; }",
        "fn f() { var<unknown> x: i32; }",
        "fn f() { var<> x: i32; }",
        "fn f() { var<function, read_write> x: i32; }",
        "fn f() { var<function, read> x: i32; }",
        "fn f() { var<function,> x: i32; }",
        "fn f() { var<function x: i32; }",
        "const_assert true",
        "const_assert ;",
        "const_assert 1 + ;",
        "const_assert 1 2;",
        "requires;",
        "requires a b;",
        "requires readonly_and_readwrite_storage_textures",
        "requires foo fn f() {}",
        "requires foo const X = 1;",
        "diagnostic();",
        "diagnostic(off);",
        "diagnostic(off,);",
        "diagnostic(off, a.);",
        "diagnostic(off, a.b.c);",
        "diagnostic(off, derivative_uniformity)",
        "diagnostic(off, derivative_uniformity) fn f() {}",
        "diagnostic(off, derivative_uniformity) const X = 1;",
        "fn f() { const_assert true }",
        "fn f() { const_assert ; }",
        "fn f() { const_assert 1 + ; }",
    ]
    for src in invalid:
        assert_true(_str_len(parse_error(src)) > 0, "invalid WGSL must be rejected: " + src)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
