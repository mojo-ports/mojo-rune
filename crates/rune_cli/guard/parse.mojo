# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Item-level parsing for `guard`.

Deviations from Rust:
- Borrowed `&[Token]` slices are owned `List[Token]` copies (`raw`, `header`, `body`, ...).
- `Item` is one struct with a `kind` tag (`ITEM_*`); the fields used per kind are listed beside
  each constant. Rust's `Option<(attrs, items)>` for a module body is `has_body` plus `inner_attrs`
  and `members`.
- Parse failure raises `Error` with the message Rust's `GuardError` carries (see guard/lex.mojo).
"""

from std.collections import Set

from rune_cli.`guard`.expr import skip_angles, step_angle_depth
from rune_cli.`guard`.lex import (
    DELIM_BRACE,
    DELIM_BRACKET,
    DELIM_PAREN,
    TOK_GROUP,
    TOK_IDENT,
    TOK_LIT,
    TOK_PUNCT,
    Token,
    collect_idents,
    is_exact_punct_pair,
    is_standalone_punct,
)

# Item kinds. Payload per kind:
#   ITEM_MOD: attrs, header (tokens before the body or `;`), has_body, inner_attrs, members, raw.
#   ITEM_USE: attrs, tree (tokens between `use` and `;`), raw.
#   ITEM_FN: attrs, is_const, ident, sig_tokens, header, body (brace group children), raw.
#   ITEM_IMPL: attrs, has_trait, ty (header tokens without `impl`), header, inner_attrs,
#       ty (header tokens without `impl`), members, raw.
#   ITEM_CONST: attrs, is_visible, ident, has_generics, generics, ty, prefix, expr, raw.
#   ITEM_OTHER: raw.
comptime ITEM_MOD = 0
comptime ITEM_USE = 1
comptime ITEM_FN = 2
comptime ITEM_IMPL = 3
comptime ITEM_CONST = 4
comptime ITEM_OTHER = 5


struct Attr(Copyable, Defaultable, Movable):
    """Rust `Attr`: an outer or inner attribute `#[...]` / `#![...]`."""

    var is_doc: Bool
    var is_inert: Bool
    var raw: List[Token]

    def __init__(out self):
        self.is_doc = False
        self.is_inert = False
        self.raw = List[Token]()


struct Item(Copyable, Defaultable, Movable):
    """Rust `Item`; see the ITEM_* layout above."""

    var kind: Int
    var attrs: List[Attr]
    var is_visible: Bool
    var is_const: Bool
    var has_trait: Bool
    var has_generics: Bool
    var has_body: Bool
    var ident: String
    var header: List[Token]
    var tree: List[Token]
    var raw: List[Token]
    var sig_tokens: List[Token]
    var body: List[Token]
    var generics: List[Token]
    var ty: List[Token]
    var prefix: List[Token]
    var expr: List[Token]
    var inner_attrs: List[Attr]
    var members: List[Item]

    def __init__(out self):
        self.kind = ITEM_OTHER
        self.attrs = List[Attr]()
        self.is_visible = False
        self.is_const = False
        self.has_trait = False
        self.has_generics = False
        self.has_body = False
        self.ident = String()
        self.header = List[Token]()
        self.tree = List[Token]()
        self.raw = List[Token]()
        self.sig_tokens = List[Token]()
        self.body = List[Token]()
        self.generics = List[Token]()
        self.ty = List[Token]()
        self.prefix = List[Token]()
        self.expr = List[Token]()
        self.inner_attrs = List[Attr]()
        self.members = List[Item]()


def _item_of(kind: Int) -> Item:
    var it = Item()
    it.kind = kind
    return it^


def _slice(tokens: List[Token], a: Int, b: Int) -> List[Token]:
    """Rust `&tokens[a..b]` as an owned copy."""
    var out = List[Token]()
    for k in range(a, b):
        out.append(tokens[k].copy())
    return out^


def _ident_at(tokens: List[Token], i: Int, name: String) -> Bool:
    return i >= 0 and i < len(tokens) and tokens[i].is_ident(name)


def _punct_at(tokens: List[Token], i: Int, ch: Int) -> Bool:
    return i >= 0 and i < len(tokens) and tokens[i].is_punct(ch)


def _group_at(tokens: List[Token], i: Int, delim: Int) -> Bool:
    return i >= 0 and i < len(tokens) and tokens[i].kind == TOK_GROUP and tokens[i].delim == delim


def _is_inert_name(name: String) -> Bool:
    return name == "doc" or name == "inline" or name == "cold" or name == "allow"


def _parse_attr_at(tokens: List[Token], i: Int, inner: Bool) raises -> Tuple[Bool, Attr, Int]:
    """Rust `parse_attr_at`: (matched, attribute, index after it)."""
    if not _punct_at(tokens, i, ord("#")):
        return (False, Attr(), i)
    var bracket_idx = i + 1
    if inner:
        if not _punct_at(tokens, i + 1, ord("!")):
            return (False, Attr(), i)
        bracket_idx = i + 2
    if not _group_at(tokens, bracket_idx, DELIM_BRACKET):
        raise Error("expected `[...]` in attribute")
    var contents = tokens[bracket_idx].children.copy()
    var single_ident = String()
    var has_single = False
    if len(contents) > 0 and contents[0].kind == TOK_IDENT and not is_exact_punct_pair(
        contents, 1, ord(":"), ord(":")
    ):
        has_single = True
        single_ident = contents[0].text
    var end = bracket_idx + 1
    var attr = Attr()
    attr.is_doc = has_single and single_ident == "doc"
    attr.is_inert = has_single and _is_inert_name(single_ident)
    attr.raw = _slice(tokens, i, end)
    return (True, attr^, end)


def _parse_attrs(tokens: List[Token], start: Int, inner: Bool) raises -> Tuple[List[Attr], Int]:
    var out = List[Attr]()
    var i = start
    while True:
        var r = _parse_attr_at(tokens, i, inner)
        if not r[0]:
            break
        out.append(r[1].copy())
        i = r[2]
    return (out^, i)


def inert(attrs: List[Attr]) -> Bool:
    for a in attrs:
        if not a.is_inert:
            return False
    return True


def collect_non_doc_attr_idents(attrs: List[Attr], mut out: Set[String]):
    for a in attrs:
        if not a.is_doc:
            collect_idents(a.raw, out)


def _parse_vis(tokens: List[Token], i: Int) -> Tuple[Bool, Int]:
    if _ident_at(tokens, i, "pub"):
        if _group_at(tokens, i + 1, DELIM_PAREN):
            return (True, i + 2)
        return (True, i + 1)
    return (False, i)


def parse_items_block(tokens: List[Token]) raises -> Tuple[List[Attr], List[Item]]:
    var attrs_and_i = _parse_attrs(tokens, 0, True)
    var inner_attrs = attrs_and_i[0].copy()
    var i = attrs_and_i[1]
    var items = List[Item]()
    while i < len(tokens):
        var r = parse_item(tokens, i)
        items.append(r[0].copy())
        i = r[1]
    return (inner_attrs^, items^)


def _find_semi(tokens: List[Token], start: Int) raises -> Int:
    for i in range(start, len(tokens)):
        if tokens[i].is_punct(ord(";")):
            return i
    raise Error("expected `;`")


def _find_top_level_delim(tokens: List[Token], start: Int, allow_semi: Bool) raises -> Int:
    var angle_depth = 0
    for i in range(start, len(tokens)):
        if angle_depth == 0 and (
            (allow_semi and tokens[i].is_punct(ord(";"))) or (tokens[i].kind == TOK_GROUP and tokens[i].delim == DELIM_BRACE)
        ):
            return i
        step_angle_depth(tokens, i, angle_depth)
    if angle_depth != 0:
        raise Error("unclosed `<` in item header")
    if allow_semi:
        raise Error("expected `;` or `{ ... }`")
    raise Error("expected `{ ... }`")


def _find_semi_or_brace(tokens: List[Token], start: Int) raises -> Int:
    return _find_top_level_delim(tokens, start, True)


def _is_strict_keyword(name: String) -> Bool:
    return (
        name == "as" or name == "break" or name == "const" or name == "continue" or name == "crate"
        or name == "else" or name == "enum" or name == "extern" or name == "false" or name == "fn"
        or name == "for" or name == "if" or name == "impl" or name == "in" or name == "let"
        or name == "loop" or name == "match" or name == "mod" or name == "move" or name == "mut"
        or name == "pub" or name == "ref" or name == "return" or name == "self" or name == "Self"
        or name == "static" or name == "struct" or name == "super" or name == "trait" or name == "true"
        or name == "type" or name == "unsafe" or name == "use" or name == "where" or name == "while"
        or name == "async" or name == "await" or name == "dyn"
    )


def _ident_non_strict_at(tokens: List[Token], i: Int) -> Bool:
    """Rust `Some(Token::Ident(n)) if !is_strict_keyword(n)` at `i`."""
    return i >= 0 and i < len(tokens) and tokens[i].kind == TOK_IDENT and not _is_strict_keyword(tokens[i].text)


def parse_item(tokens: List[Token], start: Int) raises -> Tuple[Item, Int]:
    if tokens[start].is_punct(ord(";")):
        var semi_item = _item_of(ITEM_OTHER)
        semi_item.raw = _slice(tokens, start, start + 1)
        return (semi_item^, start + 1)
    var attrs_r = _parse_attrs(tokens, start, False)
    var attrs = attrs_r[0].copy()
    var i = attrs_r[1]
    var vis = _parse_vis(tokens, i)
    var is_visible = vis[0]
    i = vis[1]
    var after_vis = i

    if i >= len(tokens):
        raise Error("expected item after attribute or visibility")

    # `use ...;`
    if tokens[i].is_ident("use"):
        var semi = _find_semi(tokens, i + 1)
        if semi == i + 1:
            raise Error("expected import path after `use`")
        var it = _item_of(ITEM_USE)
        it.attrs = attrs^
        it.tree = _slice(tokens, i + 1, semi)
        it.raw = _slice(tokens, start, semi + 1)
        return (it^, semi + 1)

    # `[unsafe] mod name (; | { ... })`
    var mod_idx = -1
    if tokens[i].is_ident("unsafe") and _ident_at(tokens, i + 1, "mod"):
        mod_idx = i + 1
    elif tokens[i].is_ident("mod"):
        mod_idx = i
    if mod_idx >= 0:
        var m = mod_idx
        if not (m + 1 < len(tokens) and tokens[m + 1].kind == TOK_IDENT):
            raise Error("expected module name")
        if m + 2 < len(tokens) and tokens[m + 2].kind == TOK_PUNCT and tokens[m + 2].ch == ord(";"):
            var it = _item_of(ITEM_MOD)
            it.attrs = attrs^
            it.header = _slice(tokens, start, m + 3)
            it.raw = _slice(tokens, start, m + 3)
            return (it^, m + 3)
        if _group_at(tokens, m + 2, DELIM_BRACE):
            var parsed = parse_items_block(tokens[m + 2].children)
            var it = _item_of(ITEM_MOD)
            it.attrs = attrs^
            it.header = _slice(tokens, start, m + 2)
            it.has_body = True
            it.inner_attrs = parsed[0].copy()
            it.members = parsed[1].copy()
            it.raw = _slice(tokens, start, m + 3)
            return (it^, m + 3)
        raise Error("expected `;` or `{ ... }` after module name")

    # `const <ident>: <ty> = <expr>;` (not `const fn` / `const unsafe fn` / `const async fn`)
    var kw_is_const_item = False
    if tokens[i].is_ident("const") and i + 1 < len(tokens):
        var nxt = tokens[i + 1].copy()
        kw_is_const_item = not (
            nxt.kind == TOK_IDENT
            and (nxt.text == "fn" or nxt.text == "unsafe" or nxt.text == "async" or nxt.text == "extern")
        )
    if kw_is_const_item:
        var semi = _find_semi(tokens, i + 1)
        var c = _parse_const_item(tokens, start, i, attrs, is_visible, semi)
        if c[0]:
            return (c[1].copy(), semi + 1)
        var other = _item_of(ITEM_OTHER)
        other.raw = _slice(tokens, start, semi + 1)
        return (other^, semi + 1)

    # `[default] [unsafe] impl ... { ... }`
    var impl_scan = i
    if _ident_at(tokens, impl_scan, "default"):
        impl_scan += 1
    if _ident_at(tokens, impl_scan, "unsafe"):
        impl_scan += 1
    if _ident_at(tokens, impl_scan, "impl"):
        return _parse_impl_item(tokens, start, impl_scan, attrs)

    # `[default] [const] [async] [unsafe] [extern ["abi"]] fn <ident> ...`
    var fnp = _match_fn_prefix(tokens, i)
    if fnp[0]:
        var is_const = fnp[1]
        var fn_idx = fnp[2]
        if not (fn_idx + 1 < len(tokens) and tokens[fn_idx + 1].kind == TOK_IDENT):
            raise Error("expected function name")
        var name = tokens[fn_idx + 1].text
        if _is_strict_keyword(name):
            raise Error("expected identifier as function name")
        var sig_i = fn_idx + 2
        if _punct_at(tokens, sig_i, ord("<")):
            sig_i = skip_angles(tokens, sig_i)
            if sig_i < 0:
                raise Error("unclosed generics on function")
        if not _group_at(tokens, sig_i, DELIM_PAREN):
            raise Error("expected function parameter list `(...)`")
        sig_i += 1
        if is_exact_punct_pair(tokens, sig_i, ord("-"), ord(">")):
            sig_i += 2
            if (
                sig_i >= len(tokens)
                or tokens[sig_i].is_ident("where")
                or tokens[sig_i].is_punct(ord(";"))
                or (tokens[sig_i].kind == TOK_GROUP and tokens[sig_i].delim == DELIM_BRACE)
            ):
                raise Error("expected return type after `->`")
        var end = _find_semi_or_brace(tokens, sig_i)
        if tokens[end].kind == TOK_GROUP and tokens[end].delim == DELIM_BRACE:
            var it = _item_of(ITEM_FN)
            it.attrs = attrs^
            it.is_const = is_const
            it.ident = name
            it.sig_tokens = _slice(tokens, after_vis, end)
            it.header = _slice(tokens, start, end)
            it.body = tokens[end].children.copy()
            it.raw = _slice(tokens, start, end + 1)
            return (it^, end + 1)
        var other = _item_of(ITEM_OTHER)
        other.raw = _slice(tokens, start, end + 1)
        return (other^, end + 1)

    # Any other item (`struct`, `enum`, `union`, `static`, `type`, `trait`, `extern`, `macro_rules!`, `foo!(...)`).
    var end = _skip_other_item(tokens, i)
    var other = _item_of(ITEM_OTHER)
    other.raw = _slice(tokens, start, end)
    return (other^, end)


def _match_fn_prefix(tokens: List[Token], start: Int) -> Tuple[Bool, Bool, Int]:
    """Rust `match_fn_prefix`: (matched, is_const, index of `fn`)."""
    var i = start
    var is_const = False
    while i < len(tokens) and tokens[i].kind == TOK_IDENT:
        var kw = tokens[i].text
        if kw == "default" or kw == "async" or kw == "unsafe":
            i += 1
        elif kw == "const":
            is_const = True
            i += 1
        elif kw == "extern":
            i += 1
            if i < len(tokens) and tokens[i].kind == TOK_LIT:
                i += 1
        elif kw == "fn":
            return (True, is_const, i)
        else:
            return (False, False, 0)
    return (False, False, 0)


def _parse_const_item(
    tokens: List[Token],
    start: Int,
    const_idx: Int,
    attrs: List[Attr],
    is_visible: Bool,
    semi: Int,
) raises -> Tuple[Bool, Item]:
    """Rust `parse_const_item`: (False, _) when the declaration has no `=`."""
    if not (const_idx + 1 < len(tokens) and tokens[const_idx + 1].kind == TOK_IDENT):
        raise Error("expected constant name")
    var ident = tokens[const_idx + 1].text
    var i = const_idx + 2
    var gen_start = i
    if _punct_at(tokens, i, ord("<")):
        i = skip_angles(tokens, i)
        if i < 0:
            raise Error("unclosed generics on const")
    var generics = _slice(tokens, gen_start, i)
    if not is_standalone_punct(tokens, i, ord(":")):
        raise Error("expected `:` after constant name")
    i += 1
    var ty_start = i
    var angle_depth = 0
    var eq_idx = -1
    for k in range(ty_start, semi):
        if angle_depth == 0 and is_standalone_punct(tokens, k, ord("=")):
            eq_idx = k
            break
        step_angle_depth(tokens, k, angle_depth)
    if eq_idx < 0:
        return (False, Item())
    var ty = _slice(tokens, ty_start, eq_idx)
    var expr = _slice(tokens, eq_idx + 1, semi)
    if len(ty) == 0 or len(expr) == 0:
        raise Error("invalid constant declaration")
    var has_where = False
    for t in ty:
        if t.is_ident("where"):
            has_where = True
    var has_generics = (len(generics) > 0 and len(generics) > 2) or has_where
    var it = _item_of(ITEM_CONST)
    it.attrs = attrs.copy()
    it.is_visible = is_visible
    it.ident = ident^
    it.has_generics = has_generics
    it.generics = generics^
    it.ty = ty^
    it.prefix = _slice(tokens, start, eq_idx + 1)
    it.expr = expr^
    it.raw = _slice(tokens, start, semi + 1)
    return (True, it^)


def _parse_impl_item(
    tokens: List[Token], start: Int, impl_idx: Int, attrs: List[Attr]
) raises -> Tuple[Item, Int]:
    var brace_idx = _find_top_level_delim(tokens, impl_idx + 1, False)
    var scan = impl_idx + 1
    if _punct_at(tokens, scan, ord("<")):
        scan = skip_angles(tokens, scan)
        if scan < 0:
            raise Error("unclosed impl generics")
    var has_trait = False
    while scan < brace_idx:
        if tokens[scan].is_ident("where"):
            break
        if tokens[scan].is_punct(ord("<")):
            var after = skip_angles(tokens, scan)
            if after >= 0 and after <= brace_idx:
                scan = after
                continue
        if tokens[scan].is_ident("for") and not _punct_at(tokens, scan + 1, ord("<")):
            has_trait = True
            break
        scan += 1
    var inner = tokens[brace_idx].children.copy()
    var inner_attrs = List[Attr]()
    var members = List[Item]()
    if not has_trait and inert(attrs):
        var parsed = parse_items_block(inner)
        inner_attrs = parsed[0].copy()
        members = parsed[1].copy()
    var it = _item_of(ITEM_IMPL)
    it.attrs = attrs.copy()
    it.has_trait = has_trait
    it.ty = _slice(tokens, impl_idx + 1, brace_idx)
    it.header = _slice(tokens, start, brace_idx)
    it.inner_attrs = inner_attrs^
    it.members = members^
    it.raw = _slice(tokens, start, brace_idx + 1)
    return (it^, brace_idx + 1)


def _skip_other_item(tokens: List[Token], i: Int) raises -> Int:
    if tokens[i].is_ident("macro_rules") and is_standalone_punct(tokens, i + 1, ord("!")):
        var group_idx = i + 3
        if _group_at(tokens, group_idx, DELIM_BRACE):
            return group_idx + 1
        if _group_at(tokens, group_idx, DELIM_PAREN) or _group_at(tokens, group_idx, DELIM_BRACKET):
            return _find_semi(tokens, group_idx + 1) + 1
        raise Error("malformed macro_rules! item")
    var kw_idx = i
    while kw_idx < len(tokens) and (
        tokens[kw_idx].is_ident("default") or tokens[kw_idx].is_ident("unsafe") or tokens[kw_idx].is_ident("auto")
    ):
        kw_idx += 1
    if kw_idx < len(tokens) and tokens[kw_idx].kind == TOK_IDENT:
        var kw = tokens[kw_idx].text
        if kw == "static":
            var name_i = kw_idx + 1
            if _ident_at(tokens, name_i, "mut"):
                name_i += 1
            if not _ident_non_strict_at(tokens, name_i):
                raise Error("expected static item name")
            if not is_standalone_punct(tokens, name_i + 1, ord(":")):
                raise Error("expected `:` after static item name")
            return _find_semi(tokens, name_i + 2) + 1
        if kw == "type":
            if not _ident_non_strict_at(tokens, kw_idx + 1):
                raise Error("expected type alias name")
            return _find_semi(tokens, kw_idx + 2) + 1
        if kw == "const":
            return _find_semi(tokens, kw_idx + 1) + 1
        if kw == "struct" or kw == "enum" or kw == "union" or kw == "trait":
            if not _ident_non_strict_at(tokens, kw_idx + 1):
                raise Error("expected item name")
            return _find_semi_or_brace(tokens, kw_idx + 2) + 1
        if kw == "extern":
            if _ident_at(tokens, kw_idx + 1, "crate"):
                return _find_semi(tokens, kw_idx + 2) + 1
            return _find_semi_or_brace(tokens, kw_idx + 1) + 1
    # Item-level macro invocation `path! group`.
    var scan = i
    if is_exact_punct_pair(tokens, scan, ord(":"), ord(":")):
        scan += 2
    if scan < len(tokens) and tokens[scan].kind == TOK_IDENT:
        scan += 1
        while is_exact_punct_pair(tokens, scan, ord(":"), ord(":")) and scan + 2 < len(tokens) and tokens[scan + 2].kind == TOK_IDENT:
            scan += 3
        if is_standalone_punct(tokens, scan, ord("!")):
            if _group_at(tokens, scan + 1, DELIM_BRACE):
                return scan + 2
            if _group_at(tokens, scan + 1, DELIM_PAREN) or _group_at(tokens, scan + 1, DELIM_BRACKET):
                return _find_semi(tokens, scan + 2) + 1
            raise Error("expected macro delimiter")
    raise Error("unexpected token while parsing item")
