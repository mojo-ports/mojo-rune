# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/parser/expr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative precedence-climbing WGSL expression & literal parser (MAX_PARSE_DEPTH-guarded).

Upstream's `impl Parser` block becomes free functions over `mut p: Parser` (Mojo has no methods
split across files). Parser and the token helpers live in parser/mod.mojo; the two modules import
each other, which Mojo 1.3 accepts."""

from std.memory import ArcPointer
from std.math import isfinite

from rune_wgsl.ast import BinOp, Expr, Literal, TemplateArg, UnOp
from rune_wgsl.check.mod import parse_mat_dims
from rune_wgsl.lexer import Span, TokenKind, WgslError
from rune_wgsl.parser.mod import MAX_PARSE_DEPTH, Parser


def is_templated_expr_ident(name: String) -> Bool:
    if name == "vec2" or name == "vec3" or name == "vec4" or name == "array" or name == "bitcast":
        return True
    return Bool(parse_mat_dims(name))


def bin_op_prec(kind: TokenKind, pending_gt: Int) -> Optional[Tuple[BinOp, Int]]:
    if kind == TokenKind.PipePipe:
        return Optional((BinOp.LogOr, 1))
    if kind == TokenKind.AmpAmp:
        return Optional((BinOp.LogAnd, 2))
    if kind == TokenKind.Pipe:
        return Optional((BinOp.BitOr, 3))
    if kind == TokenKind.Caret:
        return Optional((BinOp.BitXor, 4))
    if kind == TokenKind.Amp:
        return Optional((BinOp.BitAnd, 5))
    if kind == TokenKind.EqEq:
        return Optional((BinOp.Eq, 6))
    if kind == TokenKind.BangEq:
        return Optional((BinOp.Ne, 6))
    if kind == TokenKind.Lt:
        return Optional((BinOp.Lt, 7))
    if kind == TokenKind.LtEq:
        return Optional((BinOp.Le, 7))
    if kind == TokenKind.Gt and pending_gt == 0:
        return Optional((BinOp.Gt, 7))
    if kind == TokenKind.GtEq:
        return Optional((BinOp.Ge, 7))
    if kind == TokenKind.Shl:
        return Optional((BinOp.Shl, 8))
    if kind == TokenKind.Shr and pending_gt == 0:
        return Optional((BinOp.Shr, 8))
    if kind == TokenKind.Plus:
        return Optional((BinOp.Add, 9))
    if kind == TokenKind.Minus:
        return Optional((BinOp.Sub, 9))
    if kind == TokenKind.Star:
        return Optional((BinOp.Mul, 10))
    if kind == TokenKind.Slash:
        return Optional((BinOp.Div, 10))
    if kind == TokenKind.Percent:
        return Optional((BinOp.Mod, 10))
    return None


def check_expr_height(p: Parser, height: Int) raises WgslError:
    if p.depth + height > MAX_PARSE_DEPTH:
        raise WgslError.at(
            p.cur().span,
            "maximum WGSL nesting depth (" + String(MAX_PARSE_DEPTH) + ") exceeded",
        )


def parse_expr(mut p: Parser) raises WgslError -> Expr:
    var r = parse_prec(p, 1)
    return r[0].copy()


def parse_additive_h(mut p: Parser) raises WgslError -> Tuple[Expr, Int]:
    return parse_prec(p, 9)


def parse_prec(mut p: Parser, min_prec: Int) raises WgslError -> Tuple[Expr, Int]:
    var first = parse_unary(p)
    var lhs = first[0].copy()
    var lhs_h = first[1]
    while True:
        var info = bin_op_prec(p.cur().kind, p.pending_gt)
        if not info:
            break
        var op = info.value()[0]
        var prec = info.value()[1]
        if prec < min_prec:
            break
        check_expr_height(p, lhs_h + 1)
        _ = p.bump()
        var rhs_res = parse_prec(p, prec + 1)
        var rhs = rhs_res[0].copy()
        var rhs_h = rhs_res[1]
        lhs_h = max(lhs_h, rhs_h) + 1
        check_expr_height(p, lhs_h)
        lhs = Expr.Binary(op, ArcPointer(lhs^), ArcPointer(rhs^))
    return (lhs^, lhs_h)


def parse_unary(mut p: Parser) raises WgslError -> Tuple[Expr, Int]:
    var kind = p.cur().kind
    var has_op = True
    var op = UnOp.Neg
    if kind == TokenKind.Minus:
        op = UnOp.Neg
    elif kind == TokenKind.Bang:
        op = UnOp.Not
    elif kind == TokenKind.Tilde:
        op = UnOp.BitNot
    elif kind == TokenKind.Amp:
        op = UnOp.AddrOf
    elif kind == TokenKind.Star:
        op = UnOp.Deref
    else:
        has_op = False
    if has_op:
        p.enter_depth()
        _ = p.bump()
        var res: Tuple[Expr, Int]
        try:
            res = parse_unary(p)
        except e:
            p.exit_depth()
            raise e^
        p.exit_depth()
        var height = res[1] + 1
        check_expr_height(p, height)
        return (Expr.Unary(op, ArcPointer(res[0].copy())), height)
    return parse_postfix(p)


def looks_like_template_call(p: Parser) -> Bool:
    if not p.at(TokenKind.Lt):
        return False
    var angle_depth = 0
    var paren_depth = 0
    var idx = p.pos
    var n = len(p.tokens)
    while idx < n:
        var k = p.tokens[idx].kind
        if k == TokenKind.LParen or k == TokenKind.LBracket:
            paren_depth += 1
        elif k == TokenKind.RParen or k == TokenKind.RBracket:
            if paren_depth == 0:
                return False
            paren_depth -= 1
        elif k == TokenKind.Lt and paren_depth == 0:
            angle_depth += 1
        elif k == TokenKind.Gt and paren_depth == 0:
            angle_depth -= 1
            if angle_depth == 0:
                return idx + 1 < n and p.tokens[idx + 1].kind == TokenKind.LParen
        elif k == TokenKind.Shr and paren_depth == 0:
            if angle_depth < 2:
                return False
            angle_depth -= 2
            if angle_depth == 0:
                return idx + 1 < n and p.tokens[idx + 1].kind == TokenKind.LParen
        elif k == TokenKind.Semi or k == TokenKind.LBrace or k == TokenKind.RBrace or k == TokenKind.Eof:
            return False
        elif paren_depth == 0 and _is_template_stop_op(k):
            return False
        idx += 1
    return False


def _is_template_stop_op(k: TokenKind) -> Bool:
    return (
        k == TokenKind.AmpAmp
        or k == TokenKind.PipePipe
        or k == TokenKind.EqEq
        or k == TokenKind.BangEq
        or k == TokenKind.LtEq
        or k == TokenKind.GtEq
        or k == TokenKind.Eq
        or k == TokenKind.PlusEq
        or k == TokenKind.MinusEq
        or k == TokenKind.StarEq
        or k == TokenKind.SlashEq
        or k == TokenKind.PercentEq
        or k == TokenKind.AmpEq
        or k == TokenKind.PipeEq
        or k == TokenKind.CaretEq
        or k == TokenKind.ShlEq
        or k == TokenKind.ShrEq
        or k == TokenKind.Colon
        or k == TokenKind.Arrow
    )


def parse_postfix(mut p: Parser) raises WgslError -> Tuple[Expr, Int]:
    var first = parse_primary(p)
    var expr = first[0].copy()
    var height = first[1]
    while True:
        if p.eat(TokenKind.Dot):
            height += 1
            check_expr_height(p, height)
            var field = p.expect_ident()[0]
            expr = Expr.Member(ArcPointer(expr^), field)
        elif p.eat(TokenKind.LBracket):
            check_expr_height(p, height + 1)
            p.enter_depth()
            var index: Expr
            var idx_h: Int
            try:
                var idx_res = parse_prec(p, 1)
                index = idx_res[0].copy()
                idx_h = idx_res[1]
                _ = p.expect(TokenKind.RBracket, "']'")
            except e:
                p.exit_depth()
                raise e^
            p.exit_depth()
            height = max(height, idx_h) + 1
            check_expr_height(p, height)
            expr = Expr.Index(ArcPointer(expr^), ArcPointer(index^))
        else:
            break
    return (expr^, height)


def parse_primary(mut p: Parser) raises WgslError -> Tuple[Expr, Int]:
    if p.eat(TokenKind.LParen):
        p.enter_depth()
        var inner: Expr
        var inner_h: Int
        try:
            var inner_res = parse_prec(p, 1)
            inner = inner_res[0].copy()
            inner_h = inner_res[1]
            _ = p.expect(TokenKind.RParen, "')'")
        except e:
            p.exit_depth()
            raise e^
        p.exit_depth()
        return (inner^, inner_h)
    var tok = p.cur()
    if tok.kind == TokenKind.IntLit:
        _ = p.bump()
        return (Expr.Lit(parse_int_lit(tok.text, tok.span)), 1)
    if tok.kind == TokenKind.FloatLit:
        _ = p.bump()
        return (Expr.Lit(parse_float_lit(tok.text, tok.span)), 1)
    if tok.kind == TokenKind.Ident:
        if tok.text == "true":
            _ = p.bump()
            return (Expr.Lit(Literal.Bool(True)), 1)
        if tok.text == "false":
            _ = p.bump()
            return (Expr.Lit(Literal.Bool(False)), 1)
        _ = p.bump()
        var name = tok.text
        var template_args = List[TemplateArg]()
        var tpl_h = 0
        if is_templated_expr_ident(name) and looks_like_template_call(p):
            p.enter_depth()
            try:
                _ = p.bump()  # '<'
                var tpl_res = p.parse_template_args_h(name)
                template_args = tpl_res[0].copy()
                tpl_h = tpl_res[1]
                p.expect_gt()
            except e:
                p.exit_depth()
                raise e^
            p.exit_depth()
        if p.eat(TokenKind.LParen):
            p.enter_depth()
            var args = List[Expr]()
            var max_arg_h = tpl_h
            try:
                while not p.at(TokenKind.RParen) and not p.at(TokenKind.Eof):
                    var arg_res = parse_prec(p, 1)
                    max_arg_h = max(max_arg_h, arg_res[1])
                    args.append(arg_res[0].copy())
                    if not p.eat(TokenKind.Comma):
                        break
                _ = p.expect(TokenKind.RParen, "')'")
            except e:
                p.exit_depth()
                raise e^
            p.exit_depth()
            var height = max_arg_h + 1
            check_expr_height(p, height)
            return (Expr.Call(name, template_args^, args^), height)
        return (Expr.Ident(name), 1)
    raise WgslError.at(tok.span, "unexpected expression token '" + tok.text + "'")


def parse_decimal_u64_fast(digits: String) -> Optional[UInt64]:
    """Parses a 1 to 19 byte ASCII decimal string without overflow (10^19 - 1 < UInt64 max)."""
    var n = digits.byte_length()
    if n == 0 or n > 19:
        return None
    var acc: UInt64 = 0
    for b in digits.as_bytes():
        if b < 48 or b > 57:
            return None
        acc = acc * 10 + UInt64(b - 48)
    return Optional(acc)


def _checked_u64(digits: String, radix: UInt64) -> Optional[UInt64]:
    """Digits in `radix` (10 or 16) with overflow detection; None on empty, bad digit or overflow."""
    if digits.byte_length() == 0:
        return None
    var max_u64: UInt64 = 0xFFFFFFFFFFFFFFFF
    var acc: UInt64 = 0
    for b in digits.as_bytes():
        var d: UInt64
        if b >= 48 and b <= 57:
            d = UInt64(b - 48)
        elif radix == 16 and b >= 97 and b <= 102:
            d = UInt64(b - 87)
        elif radix == 16 and b >= 65 and b <= 70:
            d = UInt64(b - 55)
        else:
            return None
        if acc > (max_u64 - d) // radix:
            return None
        acc = acc * radix + d
    return Optional(acc)


def parse_int_lit(text: String, span: Span) raises WgslError -> Literal:
    var suffix: Optional[String] = None
    var digits = text
    var n = text.byte_length()
    if n > 0 and text.as_bytes()[n - 1] == 117:  # 'u'
        digits = String(text[byte=: n - 1])
        suffix = Optional(String("u"))
    elif n > 0 and text.as_bytes()[n - 1] == 105:  # 'i'
        digits = String(text[byte=: n - 1])
        suffix = Optional(String("i"))
    var raw: UInt64
    var maybe_raw: Optional[UInt64]
    if digits.startswith("0x") or digits.startswith("0X"):
        var hex = String(digits[byte=2:])
        if hex.byte_length() == 0:
            raise WgslError.at(span, "invalid hex literal '" + text + "': missing digits")
        maybe_raw = _checked_u64(hex, 16)
    else:
        maybe_raw = parse_decimal_u64_fast(digits)
        if not maybe_raw:
            maybe_raw = _checked_u64(digits, 10)
    if not maybe_raw:
        raise WgslError.at(span, "invalid int literal '" + text + "'")
    raw = maybe_raw.value()
    var val: Int
    if suffix and suffix.value() == "u":
        if raw > 4294967295:
            raise WgslError.at(span, "u32 literal out of range: '" + text + "'")
        val = Int(raw)
    elif suffix and suffix.value() == "i":
        if raw > 2147483647:
            raise WgslError.at(span, "i32 literal out of range: '" + text + "'")
        val = Int(raw)
    else:
        if raw > 9223372036854775807:
            raise WgslError.at(span, "abstract integer literal out of range: '" + text + "'")
        val = Int(raw)
    return Literal.Int(val, suffix)


def _float_text_ok(s: String) -> Bool:
    """Decimal float grammar: digits [. digits] [(e|E) [+|-] digits], at least one mantissa digit."""
    var bytes = s.as_bytes()
    var n = len(bytes)
    var i = 0
    var mant_digits = 0
    while i < n and bytes[i] >= 48 and bytes[i] <= 57:
        i += 1
        mant_digits += 1
    if i < n and bytes[i] == 46:  # '.'
        i += 1
        while i < n and bytes[i] >= 48 and bytes[i] <= 57:
            i += 1
            mant_digits += 1
    if mant_digits == 0:
        return False
    if i < n and (bytes[i] == 101 or bytes[i] == 69):  # 'e' / 'E'
        i += 1
        if i < n and (bytes[i] == 43 or bytes[i] == 45):  # '+' / '-'
            i += 1
        var exp_digits = 0
        while i < n and bytes[i] >= 48 and bytes[i] <= 57:
            i += 1
            exp_digits += 1
        if exp_digits == 0:
            return False
    return i == n


def parse_float_lit(text: String, span: Span) raises WgslError -> Literal:
    comptime F16_MAX: Float64 = 65504.0
    var suffix: Optional[String] = None
    var digits = text
    var n = text.byte_length()
    if n > 0 and text.as_bytes()[n - 1] == 102:  # 'f'
        digits = String(text[byte=: n - 1])
        suffix = Optional(String("f"))
    elif n > 0 and text.as_bytes()[n - 1] == 104:  # 'h'
        digits = String(text[byte=: n - 1])
        suffix = Optional(String("h"))
    if not _float_text_ok(digits):
        raise WgslError.at(span, "invalid float literal '" + text + "'")
    var val: Float64
    try:
        val = Float64(digits)
    except:
        raise WgslError.at(span, "invalid float literal '" + text + "'")
    if not isfinite(val):
        raise WgslError.at(span, "float literal out of range: '" + text + "'")
    var val32 = Float32(val)
    if suffix and suffix.value() == "f":
        if not isfinite(val32):
            raise WgslError.at(span, "f32 literal out of range: '" + text + "'")
    elif suffix and suffix.value() == "h":
        if not isfinite(val32) or abs(val) > F16_MAX:
            raise WgslError.at(span, "f16 literal out of range: '" + text + "'")
    return Literal.Float(val, suffix)
