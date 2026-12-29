# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard/expr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Type classification and pure `const` initializer parsing/literal-scrubbing for `guard`.

Deviations from Rust:
- Borrowed `&[Token]` slices are owned `List[Token]` copies.
- `ConstExpr` is one recursive struct with a `kind` tag (`CE_*`). Children live in `kids`; the
  payload fields used per kind are listed beside each `CE_*` constant.
- Parse failure is an `Error` raised inside the parser; `is_pure_const_expr` and
  `scrub_constructor_expr` turn it into `False` / `None` like Rust's `Option`.
"""

from rune_cli.`guard`.lex import (
    DELIM_BRACE,
    DELIM_BRACKET,
    DELIM_PAREN,
    LIT_BOOL,
    LIT_BYTE,
    LIT_BYTESTR,
    LIT_CHAR,
    LIT_CSTR,
    LIT_FLOAT,
    LIT_INT,
    LIT_STR,
    TOK_GROUP,
    TOK_IDENT,
    TOK_LIFETIME,
    TOK_LIT,
    TOK_PUNCT,
    Token,
    is_exact_punct_pair,
    is_punct_pair,
    is_single_punct,
    is_standalone_punct,
)

# ConstExpr kinds. Payload per kind:
#   CE_LIT: lit. CE_UNARY: op (UOP_*), kids[0]. CE_BINARY: toks (operator), kids [lhs, rhs].
#   CE_CAST: kids[0], toks (type). CE_PAREN: kids[0]. CE_TUPLE, CE_ARRAY: kids (elements).
#   CE_REPEAT: kids[0] (element), toks (length expression). CE_PATH: toks (path).
#   CE_CONCAT: nothing. CE_STRUCT: toks (path), names, has_val, kids (one per field, placeholder when
#   the field is shorthand), then one more kid when has_rest. CE_CALL: toks (callee), kids (args).
#   CE_METHOD: name, toks (turbofish), kids [receiver, args...].
comptime CE_LIT = 0
comptime CE_UNARY = 1
comptime CE_BINARY = 2
comptime CE_CAST = 3
comptime CE_PAREN = 4
comptime CE_TUPLE = 5
comptime CE_ARRAY = 6
comptime CE_REPEAT = 7
comptime CE_PATH = 8
comptime CE_CONCAT = 9
comptime CE_STRUCT = 10
comptime CE_CALL = 11
comptime CE_METHOD = 12

comptime UOP_NEG = 0
comptime UOP_NOT = 1
comptime UOP_REF = 2


struct ConstExpr(Copyable, Defaultable, Movable):
    """Rust `ConstExpr`: a parsed pure const initializer (see the CE_* layout above)."""

    var kind: Int
    var op: Int
    var lit: Token
    var toks: List[Token]
    var name: String
    var names: List[String]
    var has_val: List[Bool]
    var kids: List[ConstExpr]
    var has_rest: Bool

    def __init__(out self):
        self.kind = CE_CONCAT
        self.op = 0
        self.lit = Token()
        self.toks = List[Token]()
        self.name = String()
        self.names = List[String]()
        self.has_val = List[Bool]()
        self.kids = List[ConstExpr]()
        self.has_rest = False


def _node(kind: Int) -> ConstExpr:
    var n = ConstExpr()
    n.kind = kind
    return n^


def _slice(tokens: List[Token], a: Int, b: Int) -> List[Token]:
    """Rust `&tokens[a..b]` as an owned copy."""
    var out = List[Token]()
    for k in range(a, b):
        out.append(tokens[k].copy())
    return out^


def _has_top_level_punct(tokens: List[Token], ch: Int) -> Bool:
    for i in range(len(tokens)):
        if is_single_punct(tokens, i, ch):
            return True
    return False


def split_top_level_commas(tokens: List[Token]) -> List[List[Token]]:
    """Rust `split_top_level_commas`: a trailing comma yields no empty last part."""
    var out = List[List[Token]]()
    var start = 0
    for i in range(len(tokens)):
        if is_single_punct(tokens, i, ord(",")):
            out.append(_slice(tokens, start, i))
            start = i + 1
    if start < len(tokens):
        out.append(_slice(tokens, start, len(tokens)))
    return out^


def _is_single_group(ty: List[Token], delim: Int) -> Bool:
    """Rust `[Token::Group(delim, _)]`."""
    return len(ty) == 1 and ty[0].kind == TOK_GROUP and ty[0].delim == delim


def _is_punct_at(ty: List[Token], i: Int, ch: Int, joint: Bool) -> Bool:
    return i < len(ty) and ty[i].kind == TOK_PUNCT and ty[i].ch == ch and ty[i].joint == joint


def _position_punct(tokens: List[Token], ch: Int) -> Int:
    """Rust `iter().position(|t| t.is_punct(ch))`, -1 when absent."""
    for i in range(len(tokens)):
        if tokens[i].is_punct(ch):
            return i
    return -1


def _unwrap_paren(ty: List[Token]) -> List[Token]:
    var cur = ty.copy()
    while _is_single_group(cur, DELIM_PAREN):
        var inner = cur[0].children.copy()
        if len(inner) == 0 or _has_top_level_punct(inner, ord(",")):
            break
        cur = inner^
    return cur^


def _primitive_ident(ty0: List[Token]) -> Tuple[Bool, String]:
    """Rust `primitive_ident`: the bare name in `T`, `::T`, `(T)` or `core::primitive::T`/`std::...`."""
    var ty = _unwrap_paren(ty0)
    if is_exact_punct_pair(ty, 0, ord(":"), ord(":")):
        ty = _slice(ty, 2, len(ty))
    if len(ty) == 1 and ty[0].kind == TOK_IDENT:
        return (True, ty[0].text)
    if len(ty) == 7:
        var root = ty[0].text
        var prim = ty[3].text
        if (
            ty[0].kind == TOK_IDENT
            and (root == "core" or root == "std")
            and _is_punct_at(ty, 1, ord(":"), True)
            and _is_punct_at(ty, 2, ord(":"), False)
            and ty[3].kind == TOK_IDENT and prim == "primitive"
            and _is_punct_at(ty, 4, ord(":"), True)
            and _is_punct_at(ty, 5, ord(":"), False)
            and ty[6].kind == TOK_IDENT
        ):
            return (True, ty[6].text)
    return (False, String())


def _is_const_generic_name(id: String) -> Bool:
    return (
        id == "i8" or id == "i16" or id == "i32" or id == "i64" or id == "i128" or id == "isize"
        or id == "u8" or id == "u16" or id == "u32" or id == "u64" or id == "u128" or id == "usize"
        or id == "bool" or id == "char"
    )


def is_const_generic_scalar(ty: List[Token]) -> Bool:
    """Types that can serve as Rust const-generic parameters, array lengths, or enum discriminants."""
    var p = _primitive_ident(ty)
    return p[0] and _is_const_generic_name(p[1])


def _is_primitive_type(ty: List[Token]) -> Bool:
    var p = _primitive_ident(ty)
    return p[0] and (p[1] == "f32" or p[1] == "f64" or _is_const_generic_name(p[1]))


def _split_ref_type(ty: List[Token]) -> Tuple[Bool, Bool, String, Bool, List[Token]]:
    """Rust `split_ref_type`: (matched, has_lifetime, lifetime name, is_mut, rest)."""
    var none = List[Token]()
    if len(ty) == 0 or not (ty[0].kind == TOK_PUNCT and ty[0].ch == ord("&")):
        return (False, False, String(), False, none^)
    if is_punct_pair(ty, 0, ord("&"), ord("=")):
        return (False, False, String(), False, none^)
    var i = 1
    var has_lt = False
    var lt = String()
    if i < len(ty) and ty[i].kind == TOK_LIFETIME:
        has_lt = True
        lt = ty[i].text
        i += 1
    var is_mut = i < len(ty) and ty[i].is_ident("mut")
    if is_mut:
        i += 1
    return (True, has_lt, lt, is_mut, _slice(ty, i, len(ty)))


def is_value_type(ty0: List[Token]) -> Bool:
    """Primitive, `&str`, fixed arrays, slices, or tuples built strictly from them."""
    var ty = _unwrap_paren(ty0)
    if _is_primitive_type(ty):
        return True
    var r = _split_ref_type(ty)
    if r[0]:
        if r[3] or (r[1] and r[2] != "static"):
            return False
        var elem = _unwrap_paren(r[4])
        var p = _primitive_ident(elem)
        if p[0] and p[1] == "str":
            return True
        if _is_single_group(elem, DELIM_BRACKET):
            var inner = elem[0].children.copy()
            var semi = _position_punct(inner, ord(";"))
            if semi >= 0:
                return is_value_type(_slice(inner, 0, semi))
            return is_value_type(inner)
        return False
    if _is_single_group(ty, DELIM_BRACKET):
        var inner = ty[0].children.copy()
        var semi = _position_punct(inner, ord(";"))
        return semi >= 0 and is_value_type(_slice(inner, 0, semi))
    if _is_single_group(ty, DELIM_PAREN):
        for part in split_top_level_commas(ty[0].children):
            if not is_value_type(part):
                return False
        return True
    return False


def is_forbidden_const_type(ty0: List[Token]) -> Bool:
    var ty = _unwrap_paren(ty0)
    if len(ty) == 0:
        return True
    var first = ty[0].copy()
    if first.kind == TOK_IDENT:
        var kw = first.text
        if kw == "fn" or kw == "unsafe" or kw == "extern" or kw == "dyn" or kw == "impl":
            return True
    if first.is_ident("for") and _is_punct_at(ty, 1, ord("<"), False):
        return True
    if first.is_punct(ord("*")):
        return True
    if len(ty) == 1 and (first.is_ident("_") or first.is_punct(ord("!"))):
        return True
    if len(ty) >= 2 and ty[len(ty) - 1].kind == TOK_GROUP and is_standalone_punct(ty, len(ty) - 2, ord("!")):
        return True
    if _has_top_level_punct(ty, ord("+")):
        return True
    var r = _split_ref_type(ty)
    if r[0]:
        return r[3] or is_forbidden_const_type(r[4])
    if _is_single_group(ty, DELIM_BRACKET):
        var inner = ty[0].children.copy()
        var semi = _position_punct(inner, ord(";"))
        if semi >= 0:
            return is_forbidden_const_type(_slice(inner, 0, semi))
        return is_forbidden_const_type(inner)
    if _is_single_group(ty, DELIM_PAREN):
        for part in split_top_level_commas(ty[0].children):
            if is_forbidden_const_type(part):
                return True
        return False
    return False


def _normalized_lit(lit: Token) -> Token:
    """Rust `normalized_lit_token`: the literal kind with its suffix, value replaced by a fixed one."""
    var k = lit.lit
    var suf = lit.suffix
    if k == LIT_INT:
        return Token.lit_of(LIT_INT, "0" + suf, suf)
    if k == LIT_FLOAT:
        return Token.lit_of(LIT_FLOAT, "0.0" + suf, suf)
    if k == LIT_STR:
        return Token.lit_of(LIT_STR, "\"\"")
    if k == LIT_BYTESTR:
        return Token.lit_of(LIT_BYTESTR, "b\"\"")
    if k == LIT_CSTR:
        return Token.lit_of(LIT_CSTR, "c\"\"")
    if k == LIT_BYTE:
        return Token.lit_of(LIT_BYTE, "b'\\0'")
    if k == LIT_CHAR:
        return Token.lit_of(LIT_CHAR, "'_'")
    return Token.lit_of(LIT_BOOL, "false")


def _emit_args(kids: List[ConstExpr], start: Int, mut buf: List[Token]):
    """Comma-separated emission of `kids[start:]`."""
    for idx in range(start, len(kids)):
        if idx > start:
            buf.append(Token.punct(ord(","), False))
        _emit_scrubbed(kids[idx], buf)


def _emit_scrubbed(expr: ConstExpr, mut out: List[Token]):
    var k = expr.kind
    if k == CE_LIT:
        out.append(_normalized_lit(expr.lit))
    elif k == CE_UNARY and expr.op == UOP_NEG and expr.kids[0].kind == CE_LIT and (
        expr.kids[0].lit.lit == LIT_INT or expr.kids[0].lit.lit == LIT_FLOAT
    ):
        out.append(_normalized_lit(expr.kids[0].lit))
    elif k == CE_UNARY:
        var ch = ord("-")
        if expr.op == UOP_NOT:
            ch = ord("!")
        elif expr.op == UOP_REF:
            ch = ord("&")
        out.append(Token.punct(ch, False))
        _emit_scrubbed(expr.kids[0], out)
    elif k == CE_BINARY:
        _emit_scrubbed(expr.kids[0], out)
        out.extend(expr.toks.copy())
        _emit_scrubbed(expr.kids[1], out)
    elif k == CE_CAST:
        _emit_scrubbed(expr.kids[0], out)
        out.append(Token.ident("as"))
        out.extend(expr.toks.copy())
    elif k == CE_PAREN:
        var buf = List[Token]()
        _emit_scrubbed(expr.kids[0], buf)
        out.append(Token.group(DELIM_PAREN, buf^))
    elif k == CE_TUPLE:
        var buf = List[Token]()
        _emit_args(expr.kids, 0, buf)
        if len(expr.kids) == 1:
            buf.append(Token.punct(ord(","), False))
        out.append(Token.group(DELIM_PAREN, buf^))
    elif k == CE_ARRAY:
        var buf = List[Token]()
        _emit_args(expr.kids, 0, buf)
        out.append(Token.group(DELIM_BRACKET, buf^))
    elif k == CE_REPEAT:
        # Keep the repeat length exact because it determines the array type/layout.
        var buf = List[Token]()
        _emit_scrubbed(expr.kids[0], buf)
        buf.append(Token.punct(ord(";"), False))
        buf.extend(expr.toks.copy())
        out.append(Token.group(DELIM_BRACKET, buf^))
    elif k == CE_PATH:
        out.extend(expr.toks.copy())
    elif k == CE_CONCAT:
        out.append(Token.ident("concat"))
        out.append(Token.punct(ord("!"), False))
        var inner = List[Token]()
        inner.append(Token.lit_of(LIT_STR, "\"\""))
        out.append(Token.group(DELIM_PAREN, inner^))
    elif k == CE_STRUCT:
        out.extend(expr.toks.copy())
        var buf = List[Token]()
        for idx in range(len(expr.names)):
            if idx > 0:
                buf.append(Token.punct(ord(","), False))
            buf.append(Token.ident(expr.names[idx]))
            if expr.has_val[idx]:
                buf.append(Token.punct(ord(":"), False))
                _emit_scrubbed(expr.kids[idx], buf)
        if expr.has_rest:
            if len(expr.names) > 0:
                buf.append(Token.punct(ord(","), False))
            buf.append(Token.punct(ord("."), True))
            buf.append(Token.punct(ord("."), False))
            _emit_scrubbed(expr.kids[len(expr.names)], buf)
        out.append(Token.group(DELIM_BRACE, buf^))
    elif k == CE_CALL:
        out.extend(expr.toks.copy())
        var buf = List[Token]()
        _emit_args(expr.kids, 0, buf)
        out.append(Token.group(DELIM_PAREN, buf^))
    elif k == CE_METHOD:
        _emit_scrubbed(expr.kids[0], out)
        out.append(Token.punct(ord("."), False))
        out.append(Token.ident(expr.name))
        out.extend(expr.toks.copy())
        var buf = List[Token]()
        _emit_args(expr.kids, 1, buf)
        out.append(Token.group(DELIM_PAREN, buf^))


struct _ExprParser(Movable):
    """Rust `ExprParser`: a cursor over an owned token slice."""

    var tokens: List[Token]
    var pos: Int
    var allow_constructors: Bool

    def __init__(out self, var tokens: List[Token], allow_constructors: Bool):
        self.tokens = tokens^
        self.pos = 0
        self.allow_constructors = allow_constructors

    def _binop(self, i: Int) -> Tuple[Int, Int]:
        """Rust `peek_binop` at index `i`: (precedence, token count), precedence -1 when none."""
        var t = self.tokens.copy()
        if is_exact_punct_pair(t, i, ord("|"), ord("|")):
            return (1, 2)
        if is_exact_punct_pair(t, i, ord("&"), ord("&")):
            return (2, 2)
        if (
            is_exact_punct_pair(t, i, ord("="), ord("="))
            or is_exact_punct_pair(t, i, ord("!"), ord("="))
            or is_exact_punct_pair(t, i, ord("<"), ord("="))
            or is_exact_punct_pair(t, i, ord(">"), ord("="))
        ):
            return (3, 2)
        if is_standalone_punct(t, i, ord("<")) or is_standalone_punct(t, i, ord(">")):
            return (3, 1)
        if is_standalone_punct(t, i, ord("|")):
            return (4, 1)
        if is_standalone_punct(t, i, ord("^")):
            return (5, 1)
        if is_standalone_punct(t, i, ord("&")):
            return (6, 1)
        if is_exact_punct_pair(t, i, ord("<"), ord("<")) or is_exact_punct_pair(t, i, ord(">"), ord(">")):
            return (7, 2)
        if is_standalone_punct(t, i, ord("+")) or is_standalone_punct(t, i, ord("-")):
            return (8, 1)
        if (
            is_standalone_punct(t, i, ord("*"))
            or is_standalone_punct(t, i, ord("/"))
            or is_standalone_punct(t, i, ord("%"))
        ):
            return (9, 1)
        return (-1, 0)

    def _ident_here(self, name: String) -> Bool:
        return self.pos < len(self.tokens) and self.tokens[self.pos].is_ident(name)

    def parse_bp(mut self, min_bp: Int) raises -> ConstExpr:
        var lhs = self.parse_unary()
        while True:
            if min_bp <= 10 and self._ident_here("as"):
                self.pos += 1
                var ty_start = self.pos
                while (
                    self.pos < len(self.tokens)
                    and not self.tokens[self.pos].is_ident("as")
                    and self._binop(self.pos)[0] < 0
                    and not self.tokens[self.pos].is_punct(ord(","))
                    and not self.tokens[self.pos].is_punct(ord(";"))
                ):
                    self.pos += 1
                var ty = _slice(self.tokens, ty_start, self.pos)
                if not _is_primitive_type(ty):
                    raise Error("not a primitive cast type")
                var n = _node(CE_CAST)
                n.kids.append(lhs^)
                n.toks = ty^
                lhs = n^
                continue
            var bop = self._binop(self.pos)
            if bop[0] < 0 or bop[0] < min_bp:
                break
            var op = _slice(self.tokens, self.pos, self.pos + bop[1])
            self.pos += bop[1]
            var rhs = self.parse_bp(bop[0] + 1)
            var n = _node(CE_BINARY)
            n.toks = op^
            n.kids.append(lhs^)
            n.kids.append(rhs^)
            lhs = n^
        return lhs^

    def parse_unary(mut self) raises -> ConstExpr:
        if self.pos < len(self.tokens) and self.tokens[self.pos].kind == TOK_PUNCT:
            var ch = self.tokens[self.pos].ch
            var joint = self.tokens[self.pos].joint
            if ch == ord("-") and not joint:
                self.pos += 1
                var n = _node(CE_UNARY)
                n.op = UOP_NEG
                n.kids.append(self.parse_unary())
                return n^
            if ch == ord("!") and not joint:
                self.pos += 1
                var n = _node(CE_UNARY)
                n.op = UOP_NOT
                n.kids.append(self.parse_unary())
                return n^
            if ch == ord("&") and not is_punct_pair(self.tokens, self.pos, ord("&"), ord("=")):
                self.pos += 1
                if self._ident_here("mut") or self._ident_here("raw"):
                    raise Error("reference with mut or raw")
                var n = _node(CE_UNARY)
                n.op = UOP_REF
                n.kids.append(self.parse_unary())
                return n^
        return self.parse_postfix()

    def parse_postfix(mut self) raises -> ConstExpr:
        var expr = self.parse_primary()
        while self.allow_constructors and is_standalone_punct(self.tokens, self.pos, ord(".")):
            self.pos += 1
            if self.pos >= len(self.tokens) or self.tokens[self.pos].kind != TOK_IDENT:
                raise Error("expected method name")
            var name = self.tokens[self.pos].text
            self.pos += 1
            var tf_start = self.pos
            if is_punct_pair(self.tokens, self.pos, ord(":"), ord(":")) and _is_punct_at(
                self.tokens, self.pos + 2, ord("<"), False
            ):
                var after = skip_angles(self.tokens, self.pos + 2)
                if after < 0:
                    raise Error("unclosed turbofish")
                self.pos = after
            var turbofish = _slice(self.tokens, tf_start, self.pos)
            if self.pos >= len(self.tokens) or not _group_at(self.tokens, self.pos, DELIM_PAREN):
                raise Error("expected method arguments")
            var arg_toks = self.tokens[self.pos].children.copy()
            self.pos += 1
            var n = _node(CE_METHOD)
            n.name = name^
            n.toks = turbofish^
            n.kids.append(expr^)
            for a in parse_expr_list(arg_toks, True):
                n.kids.append(a.copy())
            expr = n^
        return expr^

    def parse_primary(mut self) raises -> ConstExpr:
        var allow = self.allow_constructors
        if self.pos >= len(self.tokens):
            raise Error("unexpected end of expression")
        var t = self.tokens[self.pos].copy()
        if t.kind == TOK_LIT:
            self.pos += 1
            var n = _node(CE_LIT)
            n.lit = t^
            return n^
        if t.kind == TOK_GROUP and t.delim == DELIM_PAREN:
            self.pos += 1
            var inner = t.children.copy()
            if len(inner) == 0:
                return _node(CE_TUPLE)
            if _has_top_level_punct(inner, ord(",")):
                var n = _node(CE_TUPLE)
                n.kids = parse_expr_list(inner, allow)
                return n^
            var n = _node(CE_PAREN)
            n.kids.append(parse_full(inner, allow))
            return n^
        if t.kind == TOK_GROUP and t.delim == DELIM_BRACKET:
            self.pos += 1
            var inner = t.children.copy()
            var semi = _position_punct(inner, ord(";"))
            if semi >= 0:
                var elem = parse_full(_slice(inner, 0, semi), allow)
                var len_toks = _slice(inner, semi + 1, len(inner))
                _ = parse_full(len_toks, False)
                var n = _node(CE_REPEAT)
                n.kids.append(elem^)
                n.toks = len_toks^
                return n^
            var n = _node(CE_ARRAY)
            n.kids = parse_expr_list(inner, allow)
            return n^
        if t.kind == TOK_IDENT and t.text == "concat":
            if is_standalone_punct(self.tokens, self.pos + 1, ord("!")) and _group_at(
                self.tokens, self.pos + 2, -1
            ):
                var inner = self.tokens[self.pos + 2].children.copy()
                var all_lits = True
                for part in split_top_level_commas(inner):
                    if not (len(part) == 1 and part[0].kind == TOK_LIT):
                        all_lits = False
                if not all_lits:
                    raise Error("concat with non-literal argument")
                self.pos += 3
                return _node(CE_CONCAT)
            return self.parse_path_or_ctor()
        if t.kind == TOK_IDENT:
            return self.parse_path_or_ctor()
        if is_exact_punct_pair(self.tokens, self.pos, ord(":"), ord(":")):
            return self.parse_path_or_ctor()
        raise Error("unexpected token in expression")

    def parse_path_or_ctor(mut self) raises -> ConstExpr:
        var start = self.pos
        if is_exact_punct_pair(self.tokens, self.pos, ord(":"), ord(":")):
            self.pos += 2
        var had_args = False
        if self.pos >= len(self.tokens) or self.tokens[self.pos].kind != TOK_IDENT:
            raise Error("expected path segment")
        var first = self.tokens[self.pos].text
        if (
            first == "if" or first == "match" or first == "loop" or first == "while" or first == "for"
            or first == "return" or first == "break" or first == "continue" or first == "async"
            or first == "unsafe" or first == "const" or first == "let" or first == "move"
            or first == "ref" or first == "mut"
        ):
            raise Error("keyword in expression position")
        self.pos += 1
        while is_exact_punct_pair(self.tokens, self.pos, ord(":"), ord(":")):
            if _is_punct_at(self.tokens, self.pos + 2, ord("<"), False):
                var after = skip_angles(self.tokens, self.pos + 2)
                if after < 0:
                    raise Error("unclosed generics in path")
                self.pos = after
                had_args = True
                continue
            if self.pos + 2 >= len(self.tokens) or self.tokens[self.pos + 2].kind != TOK_IDENT:
                raise Error("expected path segment after `::`")
            self.pos += 3
        var path = _slice(self.tokens, start, self.pos)
        if self.allow_constructors:
            if self.pos < len(self.tokens) and _group_at(self.tokens, self.pos, DELIM_PAREN):
                var arg_toks = self.tokens[self.pos].children.copy()
                self.pos += 1
                var n = _node(CE_CALL)
                n.toks = path^
                n.kids = parse_expr_list(arg_toks, True)
                return n^
            if self.pos < len(self.tokens) and _group_at(self.tokens, self.pos, DELIM_BRACE):
                var body = self.tokens[self.pos].children.copy()
                self.pos += 1
                return parse_struct_fields(path, body)
        if had_args:
            raise Error("generic path is not a value")
        var n = _node(CE_PATH)
        n.toks = path^
        return n^


def _group_at(tokens: List[Token], i: Int, delim: Int) -> Bool:
    """A group token at `i`; `delim` -1 matches any delimiter."""
    if i < 0 or i >= len(tokens) or tokens[i].kind != TOK_GROUP:
        return False
    return delim < 0 or tokens[i].delim == delim


def parse_expr_list(tokens: List[Token], allow_constructors: Bool) raises -> List[ConstExpr]:
    var out = List[ConstExpr]()
    for part in split_top_level_commas(tokens):
        if len(part) == 0:
            raise Error("empty expression in list")
        out.append(parse_full(part, allow_constructors))
    return out^


def parse_struct_fields(path: List[Token], body: List[Token]) raises -> ConstExpr:
    var names = List[String]()
    var has_val = List[Bool]()
    var kids = List[ConstExpr]()
    var rest = List[ConstExpr]()
    var parts = split_top_level_commas(body)
    for idx in range(len(parts)):
        var part = parts[idx].copy()
        if len(part) == 0:
            raise Error("empty struct field")
        if is_exact_punct_pair(part, 0, ord("."), ord(".")):
            if idx + 1 != len(parts):
                raise Error("struct rest must be last")
            rest.append(parse_full(_slice(part, 2, len(part)), True))
            continue
        if part[0].kind != TOK_IDENT:
            raise Error("expected field name")
        names.append(part[0].text)
        if len(part) == 1:
            has_val.append(False)
            kids.append(_node(CE_CONCAT))
        elif is_standalone_punct(part, 1, ord(":")):
            has_val.append(True)
            kids.append(parse_full(_slice(part, 2, len(part)), True))
        else:
            raise Error("malformed struct field")
    var n = _node(CE_STRUCT)
    n.toks = path.copy()
    n.names = names^
    n.has_val = has_val^
    n.kids = kids^
    if len(rest) == 1:
        n.has_rest = True
        n.kids.append(rest[0].copy())
    return n^


def parse_full(tokens: List[Token], allow_constructors: Bool) raises -> ConstExpr:
    var p = _ExprParser(tokens.copy(), allow_constructors)
    var expr = p.parse_bp(1)
    if p.pos != len(tokens):
        raise Error("trailing tokens in expression")
    return expr^


def is_pure_const_expr(tokens: List[Token], allow_constructors: Bool) -> Bool:
    try:
        _ = parse_full(tokens, allow_constructors)
        return True
    except:
        return False


def scrub_constructor_expr(tokens: List[Token]) -> Optional[List[Token]]:
    try:
        var expr = parse_full(tokens, True)
        var out = List[Token]()
        _emit_scrubbed(expr, out)
        return out^
    except:
        return None


def step_angle_depth(tokens: List[Token], i: Int, mut depth: Int):
    """Updates an angle-bracket nesting counter while skipping comparison/arrow pairs (`<=`, `>=`,
    `->`, `=>`)."""
    if tokens[i].is_punct(ord("<")):
        var prev_cmp = i > 0 and tokens[i - 1].kind == TOK_PUNCT and tokens[i - 1].joint and (
            tokens[i - 1].ch == ord("=") or tokens[i - 1].ch == ord("!")
        )
        var next_eq = is_punct_pair(tokens, i, ord("<"), ord("="))
        if not prev_cmp and not next_eq:
            depth += 1
    elif tokens[i].is_punct(ord(">")):
        var prev_arrow = i > 0 and tokens[i - 1].kind == TOK_PUNCT and tokens[i - 1].joint and (
            tokens[i - 1].ch == ord("-") or tokens[i - 1].ch == ord("=")
        )
        var next_eq = is_punct_pair(tokens, i, ord(">"), ord("="))
        if not prev_arrow and not next_eq and depth > 0:
            depth -= 1


def skip_angles(tokens: List[Token], start: Int) -> Int:
    """Rust `skip_angles`: index just past the `>` closing the `<` at `start`, or -1."""
    if start < 0 or start >= len(tokens) or not tokens[start].is_punct(ord("<")):
        return -1
    var i = start
    var depth = 0
    while i < len(tokens):
        var was_open = depth > 0
        step_angle_depth(tokens, i, depth)
        if was_open and depth == 0:
            return i + 1
        i += 1
    return -1
