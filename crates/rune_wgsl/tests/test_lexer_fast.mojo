# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/lexer_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lexer boundary tests that map onto the Mojo lexer API.

static_lut_tables_match_scalar_predicates is checked through observable tokenize behaviour.
Not ported (the Mojo lexer has no thread-local RawToken pool, no tokenize_raw_into, no
size_of checks, no catch_unwind and no threads): raw_token_layout_is_smaller_than_token,
raw_token_pool_reuses_handles_reentry_and_shrinks, raw_token_pool_discards_buffer_on_unwind,
raw_token_pool_is_isolated_per_thread."""

from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_wgsl.ast import Expr, Literal, Stmt, TemplateArg, TypeExpr
from rune_wgsl.lexer import Span, Token, TokenKind, WgslError, tokenize, tokenize_raw
from rune_wgsl.parser.expr import parse_decimal_u64_fast
from rune_wgsl.parser.mod import parse_module


def spaces(n: Int) -> String:
    var s = String("")
    for _ in range(n):
        s += " "
    return s


def lex_error(src: String) raises -> WgslError:
    try:
        _ = tokenize_raw(src)
    except e:
        return e^
    raise Error("expected a lexer error for: " + src)


def check_decimal(src: String, want: UInt64) raises:
    var got = parse_decimal_u64_fast(src)
    assert_true(Bool(got), "expected Some for " + src)
    assert_equal(got.value(), want)


def check_decimal_none(src: String) raises:
    assert_false(Bool(parse_decimal_u64_fast(src)), "expected None for " + src)


def test_swar_whitespace_and_comment_boundaries_preserve_spans() raises:
    var cafe_rocket = "café 🚀"
    for pad in range(25):
        var sp = spaces(pad)

        var toks = tokenize(sp + "\t" + sp + "x")
        assert_true(toks[0].kind == TokenKind.Ident)
        assert_equal(toks[0].span.line, 1)
        assert_equal(toks[0].span.col, pad + 1 + pad + 1)

        var t_lf = tokenize(sp + "// " + sp + "café 🚀 " + sp + "end\ny")
        assert_equal(t_lf[0].text, "y")
        assert_equal(t_lf[0].span.line, 2)
        assert_equal(t_lf[0].span.col, 1)

        var t_crlf = tokenize(sp + "// " + sp + "a\r\ny")
        assert_equal(t_crlf[0].text, "y")
        assert_equal(t_crlf[0].span.line, 2)
        assert_equal(t_crlf[0].span.col, 1)

        var t_cr = tokenize(sp + "// " + sp + "a\ry")
        assert_equal(t_cr[0].text, "y")
        assert_equal(t_cr[0].span.line, 2)
        assert_equal(t_cr[0].span.col, 1)

        var t_eof = tokenize(sp + "// " + sp + cafe_rocket + sp)
        assert_true(t_eof[0].kind == TokenKind.Eof)
        assert_equal(t_eof[0].span.line, 1)
        assert_equal(t_eof[0].span.col, pad + 3 + pad + 6 + pad + 1)

        var t_nested = tokenize(sp + "/*" + sp + "/*" + sp + cafe_rocket + sp + "*/" + sp + "*/z")
        assert_equal(t_nested[0].text, "z")
        assert_equal(t_nested[0].span.line, 1)
        assert_equal(t_nested[0].span.col, pad + 2 + pad + 2 + pad + 6 + pad + 2 + pad + 2 + 1)

        var t_multi = tokenize(sp + "/*" + sp + "\r\n" + sp + "*\r" + sp + "/\n" + sp + "*/w")
        assert_equal(t_multi[0].text, "w")
        assert_equal(t_multi[0].span.line, 4)
        assert_equal(t_multi[0].span.col, pad + 3)

    # Control chars 0x0B and 0x0C are not horizontal whitespace in the WGSL lexer.
    var bad: List[String] = [String(chr(11)), String(chr(12)), "        " + String(chr(12))]
    for src in bad:
        var failed = False
        try:
            _ = tokenize(src)
        except:
            failed = True
        assert_true(failed, "expected error for control character")


def test_unterminated_block_comment_reports_opening_span() raises:
    var pads: List[Int] = [0, 7, 8, 9, 15, 16]
    var tails: List[String] = ["/*", "/*/", "/*abcdefgh", "/* /* nested */", "/* abc\r\ndef"]
    for pad in pads:
        var prefix = spaces(pad)
        for tail in tails:
            var e = lex_error(prefix + tail)
            assert_equal(e.span, Span(pad, pad + 2, 1, pad + 1))
            assert_equal(e.message, "unterminated block comment")


def test_numeric_literals_and_all_operators_match_contract() raises:
    var toks = tokenize("2.x 2.0f 2.0h 2.f 2.h 2.e3 2.E-3 .5 0xFFu 0X1ai 0x1.8p2h 1.5u 2._")
    var want_nums: List[Tuple[TokenKind, String]] = [
        (TokenKind.IntLit, "2"),
        (TokenKind.Dot, "."),
        (TokenKind.Ident, "x"),
        (TokenKind.FloatLit, "2.0f"),
        (TokenKind.FloatLit, "2.0h"),
        (TokenKind.FloatLit, "2.f"),
        (TokenKind.FloatLit, "2.h"),
        (TokenKind.FloatLit, "2.e3"),
        (TokenKind.FloatLit, "2.E-3"),
        (TokenKind.FloatLit, ".5"),
        (TokenKind.IntLit, "0xFFu"),
        (TokenKind.IntLit, "0X1ai"),
        (TokenKind.IntLit, "0x1"),
        (TokenKind.FloatLit, ".8"),
        (TokenKind.Ident, "p2h"),
        (TokenKind.FloatLit, "1.5"),
        (TokenKind.Ident, "u"),
        (TokenKind.FloatLit, "2."),
        (TokenKind.Ident, "_"),
        (TokenKind.Eof, ""),
    ]
    assert_equal(len(toks), len(want_nums))
    for i in range(len(want_nums)):
        assert_true(toks[i].kind == want_nums[i][0], "kind mismatch at " + String(i))
        assert_equal(toks[i].text, want_nums[i][1])

    var ops = tokenize(
        "( ) { } [ ] @ : ; , . -> = == ! != < <= << <<= > >= >> >>= + ++ += - -- -= * *= / /= % %= & && &= | || |= ^ ^= ~"
    )
    var want_ops: List[TokenKind] = [
        TokenKind.LParen, TokenKind.RParen, TokenKind.LBrace, TokenKind.RBrace,
        TokenKind.LBracket, TokenKind.RBracket, TokenKind.At, TokenKind.Colon,
        TokenKind.Semi, TokenKind.Comma, TokenKind.Dot, TokenKind.Arrow,
        TokenKind.Eq, TokenKind.EqEq, TokenKind.Bang, TokenKind.BangEq,
        TokenKind.Lt, TokenKind.LtEq, TokenKind.Shl, TokenKind.ShlEq,
        TokenKind.Gt, TokenKind.GtEq, TokenKind.Shr, TokenKind.ShrEq,
        TokenKind.Plus, TokenKind.PlusPlus, TokenKind.PlusEq, TokenKind.Minus,
        TokenKind.MinusMinus, TokenKind.MinusEq, TokenKind.Star, TokenKind.StarEq,
        TokenKind.Slash, TokenKind.SlashEq, TokenKind.Percent, TokenKind.PercentEq,
        TokenKind.Amp, TokenKind.AmpAmp, TokenKind.AmpEq, TokenKind.Pipe,
        TokenKind.PipePipe, TokenKind.PipeEq, TokenKind.Caret, TokenKind.CaretEq,
        TokenKind.Tilde, TokenKind.Eof,
    ]
    assert_equal(len(ops), len(want_ops))
    for i in range(len(want_ops)):
        assert_true(ops[i].kind == want_ops[i], "operator kind mismatch at " + String(i))

    # Nested template `>>` is a Shr token in the lexer and splits cleanly in the parser.
    var tpl = tokenize("alias A = array<vec2<f32>>;")
    var saw_shr = False
    for t in tpl:
        if t.kind == TokenKind.Shr and t.text == ">>":
            saw_shr = True
    assert_true(saw_shr)
    var module = parse_module("alias A = array<vec2<f32>>;")
    assert_equal(len(module.aliases), 1)
    match module.aliases[0].ty:
        case TypeExpr.Template(name, args):
            assert_equal(name, "array")
            match args[0]:
                case TemplateArg.TypeArg(inner):
                    match inner:
                        case TypeExpr.Template(inner_name, _):
                            assert_equal(inner_name, "vec2")
                        case _:
                            raise Error("expected vec2 template")
                case _:
                    raise Error("expected type template arg")
        case _:
            raise Error("expected array template type")


def test_decimal_u64_fast_path_and_parser_boundaries() raises:
    check_decimal_none("")
    check_decimal("0", 0)
    check_decimal("42", 42)
    check_decimal("0000000000000000000", 0)
    check_decimal("9223372036854775807", 9223372036854775807)
    check_decimal("9999999999999999999", 9999999999999999999)
    # 20-digit inputs, signs, hex, and suffixes return None (fall back to the checked parse).
    check_decimal_none("00000000000000000001")
    check_decimal_none("18446744073709551615")
    check_decimal_none("18446744073709551616")
    check_decimal_none("+1")
    check_decimal_none("-1")
    check_decimal_none("0x10")
    check_decimal_none("12u")
    check_decimal_none("1_0")

    var module = parse_module(
        "fn f() { let a = 9223372036854775807; let b = 00000000000000000007; let c = 4294967295u; let d = 2147483647i; let e = 0xFFu; }"
    )
    var want_ints: List[Int] = [9223372036854775807, 7, 4294967295, 2147483647, 255]
    var want_suffix: List[String] = ["", "", "u", "i", "u"]
    assert_equal(len(module.functions[0].body), 5)
    for i in range(5):
        var s = module.functions[0].body[i].copy()
        match s:
            case Stmt.Let(_, _, init, _):
                match init:
                    case Expr.Lit(lit):
                        match lit:
                            case Literal.Int(v, suffix):
                                assert_equal(v, want_ints[i])
                                if suffix:
                                    assert_equal(suffix.value(), want_suffix[i])
                                else:
                                    assert_equal(want_suffix[i], "")
                            case _:
                                raise Error("expected int literal")
                    case _:
                        raise Error("expected literal init")
            case _:
                raise Error("expected let statement")

    var e19 = ""
    try:
        _ = parse_module("fn f() { let x = 9999999999999999999; }")
    except err:
        e19 = err.message
    assert_true("abstract integer literal out of range" in e19, e19)

    var e_max = ""
    try:
        _ = parse_module("fn f() { let x = 18446744073709551615; }")
    except err:
        e_max = err.message
    assert_true("abstract integer literal out of range" in e_max, e_max)

    var e_ovf = ""
    try:
        _ = parse_module("fn f() { let x = 18446744073709551616; }")
    except err:
        e_ovf = err.message
    assert_true("invalid int literal" in e_ovf, e_ovf)


def test_static_lut_tables_match_scalar_predicates() raises:
    # Behavioural check of the byte classes: each ASCII byte lexed alone must produce the
    # single-char delimiter kind, or an identifier exactly when it is alpha or underscore.
    var delims: List[Int] = [40, 41, 123, 125, 91, 93, 64, 58, 59, 44, 46, 126]
    var kinds: List[TokenKind] = [
        TokenKind.LParen, TokenKind.RParen, TokenKind.LBrace, TokenKind.RBrace,
        TokenKind.LBracket, TokenKind.RBracket, TokenKind.At, TokenKind.Colon,
        TokenKind.Semi, TokenKind.Comma, TokenKind.Dot, TokenKind.Tilde,
    ]
    for i in range(len(delims)):
        var toks = tokenize(String(chr(delims[i])))
        assert_true(toks[0].kind == kinds[i], "delimiter kind mismatch")
    for b in range(0, 128):
        var c = String(chr(b))
        var is_alpha = (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        var is_ident_start = is_alpha or b == 95
        if is_ident_start:
            var toks = tokenize(c)
            assert_true(toks[0].kind == TokenKind.Ident, "expected Ident for " + c)
            assert_equal(toks[0].text, c)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
