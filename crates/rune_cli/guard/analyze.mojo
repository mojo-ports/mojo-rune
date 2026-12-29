# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pinning analysis, body contract extraction, and scrubbing for `guard`.

Deviations from Rust:
- Borrowed `&[Token]` slices are owned `List[Token]` copies (`_sub`).
- `BodyEntry::Const` and `BodyEntry::Opaque` are one struct (`is_const`); the const payload is an `Item`
  with kind ITEM_CONST, the opaque payload is `raw`.
- `Option<&HashSet<String>>` is a `Bool` (crate context present) plus a `Set[String]`.
- `Result<_, GuardError>` is `raises`; the error message is carried by `Error`.
- `collect_crate_pinned` returns `Tuple[Bool, Set[String]]`; the Bool is False where Rust returns `None`.
- `contract_with_pinned` returns the Rust `format!("{rendered}\n{:?}", contracts)` string.
"""

from std.collections import Set

from rune_cli.`guard`.expr import (
    is_const_generic_scalar,
    is_forbidden_const_type,
    is_pure_const_expr,
    is_value_type,
    scrub_constructor_expr,
    step_angle_depth,
)
from rune_cli.`guard`.lex import (
    DELIM_BRACE,
    DELIM_BRACKET,
    DELIM_PAREN,
    TOK_GROUP,
    TOK_IDENT,
    TOK_LIFETIME,
    TOK_LIT,
    TOK_PUNCT,
    Token,
    _debug_str,
    canonical_ident,
    collect_idents,
    is_exact_punct_pair,
    is_standalone_punct,
    lex,
    render_tokens,
    write_tokens,
)
from rune_cli.`guard`.parse import (
    ITEM_CONST,
    ITEM_FN,
    ITEM_IMPL,
    ITEM_MOD,
    ITEM_USE,
    Attr,
    Item,
    _match_fn_prefix,
    collect_non_doc_attr_idents,
    inert,
    parse_item,
    parse_items_block,
)

comptime SCRUB_NONE = 0
comptime SCRUB_WHOLE_VALUE = 1
comptime SCRUB_LITERAL_LEAVES = 2


struct ConstRec(Copyable, Defaultable, Movable):
    """Rust `(String, bool, HashSet<String>)` tuple of a const for `propagate_pinned`."""

    var name: String
    var eligible: Bool
    var idents: Set[String]

    def __init__(out self):
        self.name = String()
        self.eligible = False
        self.idents = Set[String]()

    def __init__(out self, var name: String, eligible: Bool, var idents: Set[String]):
        self.name = name^
        self.eligible = eligible
        self.idents = idents^


struct BodyEntry(Copyable, Defaultable, Movable):
    """Rust `BodyEntry`: `is_const` selects `item` (ITEM_CONST), otherwise `raw` is an opaque run."""

    var is_const: Bool
    var item: Item
    var raw: List[Token]

    def __init__(out self):
        self.is_const = False
        self.item = Item()
        self.raw = List[Token]()


struct FileAnalysis(Copyable, Defaultable, Movable):
    """Rust `FileAnalysis`."""

    var pinned: Set[String]
    var consts: List[ConstRec]
    var has_external_mod: Bool

    def __init__(out self):
        self.pinned = Set[String]()
        self.consts = List[ConstRec]()
        self.has_external_mod = False


struct ScrubCtx(Movable):
    """Rust `ScrubCtx`: the emitted contract text is returned by `contract_with_pinned`."""

    var pinned: Set[String]
    var contracts: List[String]
    var has_external_mod: Bool
    var has_crate_context: Bool

    def __init__(out self, var pinned: Set[String], has_external_mod: Bool, has_crate_context: Bool):
        self.pinned = pinned^
        self.contracts = List[String]()
        self.has_external_mod = has_external_mod
        self.has_crate_context = has_crate_context


# --- token helpers ----------------------------------------------------------------------------------


def _sub(tokens: List[Token], a: Int, b: Int) -> List[Token]:
    """Rust `&tokens[a..b]` as an owned copy."""
    var out = List[Token]()
    for k in range(a, b):
        out.append(tokens[k].copy())
    return out^


def _has(tokens: List[Token], i: Int) -> Bool:
    return i >= 0 and i < len(tokens)


def _ident_is(tokens: List[Token], i: Int, name: String) -> Bool:
    return _has(tokens, i) and tokens[i].is_ident(name)


def _punct_is(tokens: List[Token], i: Int, ch: Int) -> Bool:
    return _has(tokens, i) and tokens[i].is_punct(ch)


def _kind_is(tokens: List[Token], i: Int, kind: Int) -> Bool:
    return _has(tokens, i) and tokens[i].kind == kind


def _group_is(tokens: List[Token], i: Int, delim: Int) -> Bool:
    return _has(tokens, i) and tokens[i].kind == TOK_GROUP and tokens[i].delim == delim


def _punct_in(tok: Token, chars: String) -> Bool:
    """Rust `Token::Punct(c, _)` where `c` is one of `chars`."""
    if tok.kind != TOK_PUNCT:
        return False
    for b in chars.as_bytes():
        if Int(b) == tok.ch:
            return True
    return False


def _word_in(word: String, words: String) -> Bool:
    """True when `word` is one of the space-separated `words`."""
    return (" " + word + " ") in (" " + words + " ")


# --- scrub mode -------------------------------------------------------------------------------------


def const_scrub_mode(c: Item, has_external_mod: Bool, has_crate_context: Bool) -> Int:
    if c.ident == "_" or not inert(c.attrs) or c.has_generics or is_forbidden_const_type(c.ty):
        return SCRUB_NONE
    var may_escape = c.is_visible or has_external_mod
    if is_const_generic_scalar(c.ty) and may_escape and not has_crate_context:
        return SCRUB_NONE
    if is_value_type(c.ty) and is_pure_const_expr(c.expr, False):
        return SCRUB_WHOLE_VALUE
    if not is_const_generic_scalar(c.ty) and is_pure_const_expr(c.expr, True):
        return SCRUB_LITERAL_LEAVES
    return SCRUB_NONE


def collect_use_rename_idents(tokens: List[Token], mut out: Set[String]):
    for idx in range(len(tokens)):
        if tokens[idx].kind == TOK_IDENT and _ident_is(tokens, idx + 1, "as"):
            out.add(canonical_ident(tokens[idx].text))
        elif tokens[idx].kind == TOK_GROUP and tokens[idx].delim == DELIM_BRACE:
            collect_use_rename_idents(tokens[idx].children, out)


# --- body scanning ----------------------------------------------------------------------------------


def starts_body_item(tokens: List[Token], start: Int) -> Bool:
    var i = start
    while _punct_is(tokens, i, ord("#")):
        if _group_is(tokens, i + 1, DELIM_BRACKET):
            i += 2
        else:
            return False
    if _ident_is(tokens, i, "pub"):
        return True
    if not _kind_is(tokens, i, TOK_IDENT):
        return False
    var kw = tokens[i].text
    if _word_in(kw, "struct enum union trait impl mod use type static"):
        return True
    if kw == "macro_rules":
        return is_standalone_punct(tokens, i + 1, ord("!"))
    if kw == "fn":
        return _kind_is(tokens, i + 1, TOK_IDENT)
    if kw == "const":
        var named = _kind_is(tokens, i + 1, TOK_IDENT) and tokens[i + 1].text != "move"
        var kw_next = (
            _ident_is(tokens, i + 1, "fn")
            or _ident_is(tokens, i + 1, "unsafe")
            or _ident_is(tokens, i + 1, "async")
            or _ident_is(tokens, i + 1, "extern")
        )
        var typed = _has(tokens, i + 2) and (
            is_standalone_punct(tokens, i + 2, ord(":")) or tokens[i + 2].is_punct(ord("<"))
        )
        return named and not _group_is(tokens, i + 1, DELIM_BRACE) and (kw_next or typed)
    if kw == "async":
        var m = _match_fn_prefix(tokens, i)
        return m[0] and _kind_is(tokens, m[2] + 1, TOK_IDENT)
    if kw == "unsafe":
        if (
            _ident_is(tokens, i + 1, "trait")
            or _ident_is(tokens, i + 1, "impl")
            or _ident_is(tokens, i + 1, "mod")
            or _ident_is(tokens, i + 1, "extern")
        ):
            return True
        var m = _match_fn_prefix(tokens, i)
        return m[0] and _kind_is(tokens, m[2] + 1, TOK_IDENT)
    if kw == "extern":
        var after = i + 2 if _kind_is(tokens, i + 1, TOK_LIT) else i + 1
        return (
            _ident_is(tokens, after, "crate")
            or _group_is(tokens, after, DELIM_BRACE)
            or (_ident_is(tokens, after, "fn") and _kind_is(tokens, after + 1, TOK_IDENT))
        )
    return False


def validate_let_stmt(tokens: List[Token], let_idx: Int) raises:
    var i = let_idx + 1
    var angle = 0
    var pat_tokens = 0
    var saw_binding = False
    while i < len(tokens):
        if angle == 0 and (
            tokens[i].is_punct(ord(";"))
            or is_standalone_punct(tokens, i, ord(":"))
            or is_standalone_punct(tokens, i, ord("="))
        ):
            break
        if not (tokens[i].is_ident("mut") or tokens[i].is_ident("ref")):
            saw_binding = True
        pat_tokens += 1
        step_angle_depth(tokens, i, angle)
        i += 1
    if pat_tokens == 0 or not saw_binding:
        raise Error("expected pattern after `let`")
    if i < len(tokens) and is_standalone_punct(tokens, i, ord(":")):
        i += 1
        var ty_start = i
        angle = 0
        while i < len(tokens):
            if angle == 0 and (tokens[i].is_punct(ord(";")) or is_standalone_punct(tokens, i, ord("="))):
                break
            step_angle_depth(tokens, i, angle)
            i += 1
        if i == ty_start:
            raise Error("expected type after `:` in `let` statement")
    if i < len(tokens) and is_standalone_punct(tokens, i, ord("=")):
        i += 1
        var init_start = i
        while i < len(tokens) and not tokens[i].is_punct(ord(";")):
            i += 1
        if i == init_start or tokens[init_start].is_ident("else"):
            raise Error("expected expression after `=` in `let` statement")
    if i >= len(tokens) or not tokens[i].is_punct(ord(";")):
        raise Error("expected `;` at end of `let` statement")


def split_macro_commas(tokens: List[Token]) -> List[List[Token]]:
    var parts = List[List[Token]]()
    var start = 0
    var angle = 0
    for i in range(len(tokens)):
        if angle == 0 and tokens[i].is_punct(ord(",")):
            parts.append(_sub(tokens, start, i))
            start = i + 1
            continue
        step_angle_depth(tokens, i, angle)
    if start < len(tokens):
        parts.append(_sub(tokens, start, len(tokens)))
    return parts^


def has_pattern_only_binding(tokens: List[Token]) -> Bool:
    for i in range(len(tokens)):
        if tokens[i].is_punct(ord("@")):
            return True
        if tokens[i].is_ident("ref"):
            return True
        if tokens[i].is_ident("mut"):
            var ok_prev = i > 0 and _punct_in(tokens[i - 1], "&*")
            if not ok_prev:
                return True
        if tokens[i].kind == TOK_GROUP and (tokens[i].delim == DELIM_PAREN or tokens[i].delim == DELIM_BRACKET):
            if has_pattern_only_binding(tokens[i].children):
                return True
    return False


def looks_like_expr(tokens: List[Token]) -> Bool:
    var n = len(tokens)
    if n == 0:
        return False
    if (
        _punct_in(tokens[0], "+/%^=<>,;?@")
        or is_standalone_punct(tokens, 0, ord("."))
        or is_exact_punct_pair(tokens, 0, ord("&"), ord("&"))
        or is_exact_punct_pair(tokens, 0, ord("|"), ord("|"))
        or is_exact_punct_pair(tokens, 0, ord("-"), ord(">"))
        or is_exact_punct_pair(tokens, 0, ord("="), ord(">"))
        or is_standalone_punct(tokens, 0, ord(":"))
    ):
        return False
    var last_idx = n - 1
    var last = tokens[last_idx].copy()
    if (
        _punct_in(last, "=+-*/%&|^!<>:@;")
        or is_standalone_punct(tokens, last_idx, ord("."))
        or (last.kind == TOK_IDENT and _word_in(last.text, "as if else match in for while let"))
    ):
        return False
    var angle = 0
    for i in range(n):
        if angle == 0 and (
            tokens[i].is_punct(ord(";"))
            or tokens[i].is_punct(ord("@"))
            or is_exact_punct_pair(tokens, i, ord("="), ord(">"))
        ):
            return False
        if tokens[i].is_ident("ref"):
            return False
        if tokens[i].is_ident("mut"):
            var ok_prev = (i > 0 and _punct_in(tokens[i - 1], "&*")) or (
                i >= 2 and tokens[i - 1].is_ident("raw") and tokens[i - 2].is_punct(ord("&"))
            )
            if not ok_prev:
                return False
        if angle == 0 and tokens[i].is_ident("if") and i > 0:
            var prev = tokens[i - 1].copy()
            var can_precede_if = prev.kind == TOK_PUNCT or (
                prev.kind == TOK_IDENT and _word_in(prev.text, "else return break yield in move")
            )
            if not can_precede_if:
                return False
        if tokens[i].kind == TOK_GROUP:
            if tokens[i].delim == DELIM_PAREN or tokens[i].delim == DELIM_BRACKET:
                if has_pattern_only_binding(tokens[i].children):
                    return False
            elif tokens[i].delim == DELIM_BRACE:
                # Reject struct rest patterns `{ a, .. }` and `{ .. }` with no expression after `..`.
                var nin = len(tokens[i].children)
                if nin >= 2 and is_exact_punct_pair(tokens[i].children, nin - 2, ord("."), ord(".")):
                    return False
        step_angle_depth(tokens, i, angle)
    return True


def safe_macro_args_valid(name: String, inner: List[Token]) -> Bool:
    if len(inner) == 0:
        return True
    if name == "vec":
        var semi = -1
        var count = 0
        for i in range(len(inner)):
            if inner[i].is_punct(ord(";")):
                count += 1
                if semi < 0:
                    semi = i
        if semi >= 0:
            return (
                count == 1
                and looks_like_expr(_sub(inner, 0, semi))
                and looks_like_expr(_sub(inner, semi + 1, len(inner)))
            )
    for part in split_macro_commas(inner):
        if not looks_like_expr(part):
            return False
    return True


def _is_safe_macro(name: String) -> Bool:
    return _word_in(
        name,
        "format format_args vec matches println eprintln assert assert_eq debug_assert panic unreachable todo",
    )


def starts_ctrl_flow(tokens: List[Token], i: Int) -> Bool:
    if tokens[i].kind == TOK_IDENT:
        return _word_in(tokens[i].text, "if match loop while for unsafe async const")
    if tokens[i].kind == TOK_GROUP and tokens[i].delim == DELIM_BRACE:
        return True
    if tokens[i].kind == TOK_LIFETIME:
        return is_standalone_punct(tokens, i + 1, ord(":"))
    return False


def _const_entry(var item: Item) -> BodyEntry:
    var e = BodyEntry()
    e.is_const = True
    e.item = item^
    return e^


def _opaque_entry(var raw: List[Token]) -> BodyEntry:
    var e = BodyEntry()
    e.is_const = False
    e.raw = raw^
    return e^


def scan_body_tokens(tokens: List[Token], in_brace: Bool, mut entries: List[BodyEntry]) raises:
    var i = 0
    var at_stmt_start = in_brace
    # Distinguishes true statement boundaries (where a leading `=` is a syntax error) from brace
    # tails that may continue a destructuring or dereferenced assignment LHS.
    var hard_stmt_start = in_brace
    var stmt_is_ctrl_flow = False
    while i < len(tokens):
        # Preserve statement-start tracking across inner attributes (`#![...]`).
        if (
            in_brace
            and at_stmt_start
            and tokens[i].is_punct(ord("#"))
            and _punct_is(tokens, i + 1, ord("!"))
            and _group_is(tokens, i + 2, DELIM_BRACKET)
        ):
            i += 3
            continue

        if in_brace and at_stmt_start and starts_body_item(tokens, i):
            var r = parse_item(tokens, i)
            var item = r[0].copy()
            var nxt = r[1]
            if item.kind == ITEM_CONST:
                item.is_visible = False
                entries.append(_const_entry(item^))
            else:
                entries.append(_opaque_entry(item.raw.copy()))
            i = nxt
            at_stmt_start = True
            hard_stmt_start = True
            stmt_is_ctrl_flow = False
            continue

        # Preserve statement-start tracking across outer attributes attached to non-item statements.
        if (
            in_brace
            and at_stmt_start
            and tokens[i].is_punct(ord("#"))
            and _group_is(tokens, i + 1, DELIM_BRACKET)
        ):
            i += 2
            continue

        if in_brace and at_stmt_start:
            if tokens[i].is_ident("let"):
                validate_let_stmt(tokens, i)
            elif hard_stmt_start and is_standalone_punct(tokens, i, ord("=")):
                raise Error("unexpected `=` at start of statement")
            stmt_is_ctrl_flow = starts_ctrl_flow(tokens, i) or (tokens[i].is_ident("else") and hard_stmt_start)

        # Macro invocation `path! group`.
        var mac_start = i
        var scan = i
        var has_leading_colon = is_exact_punct_pair(tokens, scan, ord(":"), ord(":"))
        if has_leading_colon:
            scan += 2
        if _kind_is(tokens, scan, TOK_IDENT):
            var first = tokens[scan].text
            var segments = 1
            scan += 1
            while is_exact_punct_pair(tokens, scan, ord(":"), ord(":")) and _kind_is(tokens, scan + 2, TOK_IDENT):
                segments += 1
                scan += 3
            if is_standalone_punct(tokens, scan, ord("!")) and _kind_is(tokens, scan + 1, TOK_GROUP):
                var delim = tokens[scan + 1].delim
                var inner = tokens[scan + 1].children.copy()
                var is_safe = not has_leading_colon and segments == 1 and _is_safe_macro(first)
                var macro_entries = List[BodyEntry]()
                var ok = False
                if is_safe and safe_macro_args_valid(first, inner):
                    try:
                        scan_body_tokens(inner, False, macro_entries)
                        ok = True
                    except:
                        ok = False
                if ok:
                    for e in macro_entries:
                        entries.append(e.copy())
                else:
                    entries.append(_opaque_entry(_sub(tokens, mac_start, scan + 2)))
                i = scan + 2
                at_stmt_start = in_brace and delim == DELIM_BRACE
                hard_stmt_start = at_stmt_start and stmt_is_ctrl_flow
                if at_stmt_start:
                    stmt_is_ctrl_flow = False
                continue

        if tokens[i].kind == TOK_GROUP and tokens[i].delim == DELIM_BRACE:
            scan_body_tokens(tokens[i].children, True, entries)
            at_stmt_start = in_brace
            hard_stmt_start = in_brace and stmt_is_ctrl_flow
            stmt_is_ctrl_flow = False
        elif tokens[i].kind == TOK_GROUP:
            scan_body_tokens(tokens[i].children, False, entries)
            at_stmt_start = False
            hard_stmt_start = False
        elif tokens[i].is_punct(ord(";")):
            at_stmt_start = in_brace
            hard_stmt_start = in_brace
            stmt_is_ctrl_flow = False
        else:
            at_stmt_start = False
            hard_stmt_start = False
        i += 1


# --- pinning ----------------------------------------------------------------------------------------


def propagate_pinned(mut pinned: Set[String], consts: List[ConstRec]):
    var changed = True
    while changed:
        changed = False
        for c in consts:
            if not c.eligible or c.name in pinned:
                for ident in c.idents:
                    if ident not in pinned:
                        pinned.add(ident)
                        changed = True


def analyze_body(body: List[Token]) raises -> Tuple[Set[String], List[BodyEntry]]:
    var entries = List[BodyEntry]()
    scan_body_tokens(body, True, entries)
    var pinned = Set[String]()
    var local_consts = List[ConstRec]()
    for entry in entries:
        if entry.is_const:
            collect_non_doc_attr_idents(entry.item.attrs, pinned)
            collect_idents(entry.item.generics, pinned)
            collect_idents(entry.item.ty, pinned)
            var init_idents = Set[String]()
            collect_idents(entry.item.expr, init_idents)
            var mode = const_scrub_mode(entry.item, False, True)
            local_consts.append(
                ConstRec(canonical_ident(entry.item.ident), mode != SCRUB_NONE, init_idents^)
            )
        else:
            collect_idents(entry.raw, pinned)
    propagate_pinned(pinned, local_consts)
    return (pinned^, entries^)


def analyze_fn(f: Item, is_free_main: Bool, mut pinned: Set[String]) raises:
    collect_non_doc_attr_idents(f.attrs, pinned)
    collect_idents(f.sig_tokens, pinned)
    var r = analyze_body(f.body)
    if is_free_main or f.is_const or not inert(f.attrs):
        collect_idents(f.body, pinned)
    else:
        for x in r[0]:
            pinned.add(x)


def analyze_const(c: Item, has_external_mod: Bool, has_crate_context: Bool, mut out: FileAnalysis):
    collect_non_doc_attr_idents(c.attrs, out.pinned)
    collect_idents(c.generics, out.pinned)
    collect_idents(c.ty, out.pinned)
    var init_idents = Set[String]()
    collect_idents(c.expr, init_idents)
    var mode = const_scrub_mode(c, has_external_mod, has_crate_context)
    out.consts.append(ConstRec(canonical_ident(c.ident), mode != SCRUB_NONE, init_idents^))


def analyze_items(
    items: List[Item], has_external_mod: Bool, has_crate_context: Bool, mut out: FileAnalysis
) raises:
    for item in items:
        if item.kind == ITEM_MOD:
            collect_non_doc_attr_idents(item.attrs, out.pinned)
            if item.has_body:
                collect_non_doc_attr_idents(item.inner_attrs, out.pinned)
                analyze_items(item.members, has_external_mod, has_crate_context, out)
        elif item.kind == ITEM_USE:
            collect_non_doc_attr_idents(item.attrs, out.pinned)
            collect_use_rename_idents(item.tree, out.pinned)
        elif item.kind == ITEM_FN:
            analyze_fn(item, canonical_ident(item.ident) == "main", out.pinned)
        elif item.kind == ITEM_IMPL:
            collect_non_doc_attr_idents(item.attrs, out.pinned)
            collect_idents(item.ty, out.pinned)
            if item.has_trait or not inert(item.attrs):
                collect_idents(item.raw, out.pinned)
            else:
                collect_non_doc_attr_idents(item.inner_attrs, out.pinned)
                for member in item.members:
                    if member.kind == ITEM_FN:
                        analyze_fn(member, False, out.pinned)
                    elif member.kind == ITEM_CONST:
                        analyze_const(member, has_external_mod, has_crate_context, out)
                    else:
                        collect_idents(member.raw, out.pinned)
        elif item.kind == ITEM_CONST:
            analyze_const(item, has_external_mod, has_crate_context, out)
        else:
            collect_idents(item.raw, out.pinned)


def file_has_external_mod(items: List[Item]) -> Bool:
    for item in items:
        if item.kind == ITEM_MOD:
            if not item.has_body:
                return True
            if file_has_external_mod(item.members):
                return True
    return False


def analyze_file(inner_attrs: List[Attr], items: List[Item], has_crate_context: Bool) raises -> FileAnalysis:
    var has_external = file_has_external_mod(items)
    var out = FileAnalysis()
    out.has_external_mod = has_external
    collect_non_doc_attr_idents(inner_attrs, out.pinned)
    analyze_items(items, has_external, has_crate_context, out)
    return out^


def collect_crate_pinned(other_sources: List[String]) -> Tuple[Bool, Set[String]]:
    var pinned = Set[String]()
    var consts = List[ConstRec]()
    for src in other_sources:
        try:
            var tokens = lex(src)
            var parsed = parse_items_block(tokens)
            var analysis = analyze_file(parsed[0], parsed[1], True)
            for x in analysis.pinned:
                pinned.add(x)
            for c in analysis.consts:
                consts.append(c.copy())
        except:
            return (False, Set[String]())
    propagate_pinned(pinned, consts)
    return (True, pinned^)


# --- emission ---------------------------------------------------------------------------------------


def write_spaced(tokens: List[Token], mut out: String):
    if len(tokens) == 0:
        return
    var n = out.byte_length()
    if n > 0 and Int(out.as_bytes()[n - 1]) != 32:
        out += " "
    write_tokens(tokens, out)


def _debug_list(items: List[String]) -> String:
    """Rust `{:?}` of a `Vec<String>`."""
    var out = String("[")
    for i in range(len(items)):
        if i > 0:
            out += ", "
        out += _debug_str(items[i])
    out += "]"
    return out


def emit_const(ctx: ScrubCtx, c: Item, mut out: String):
    if canonical_ident(c.ident) in ctx.pinned:
        write_spaced(c.raw, out)
        return
    var mode = const_scrub_mode(c, ctx.has_external_mod, ctx.has_crate_context)
    if mode == SCRUB_NONE:
        write_spaced(c.raw, out)
    elif mode == SCRUB_WHOLE_VALUE:
        write_spaced(c.prefix, out)
        out += " () ;"
    else:
        var scrubbed = scrub_constructor_expr(c.expr)
        if scrubbed:
            write_spaced(c.prefix, out)
            write_spaced(scrubbed.value(), out)
            out += " ;"
        else:
            write_spaced(c.raw, out)


def emit_fn(mut ctx: ScrubCtx, f: Item, is_free_main: Bool, mut out: String) raises:
    if is_free_main or f.is_const or not inert(f.attrs):
        write_spaced(f.raw, out)
        return
    var r = analyze_body(f.body)
    var block_pinned = r[0].copy()
    var entries = r[1].copy()
    for entry in entries:
        if entry.is_const:
            var mode = const_scrub_mode(entry.item, False, True)
            if mode == SCRUB_NONE or canonical_ident(entry.item.ident) in block_pinned:
                ctx.contracts.append(render_tokens(entry.item.raw))
        else:
            ctx.contracts.append(render_tokens(entry.raw))
    write_spaced(f.header, out)
    out += " {}"


def emit_items(mut ctx: ScrubCtx, items: List[Item], in_impl: Bool, mut out: String) raises:
    for item in items:
        if item.kind == ITEM_MOD and item.has_body and inert(item.attrs):
            write_spaced(item.header, out)
            out += " { "
            for a in item.inner_attrs:
                write_spaced(a.raw, out)
            emit_items(ctx, item.members, False, out)
            out += " }"
        elif item.kind == ITEM_FN:
            emit_fn(ctx, item, not in_impl and canonical_ident(item.ident) == "main", out)
        elif item.kind == ITEM_CONST:
            emit_const(ctx, item, out)
        elif item.kind == ITEM_IMPL and not item.has_trait and inert(item.attrs):
            write_spaced(item.header, out)
            out += " { "
            for a in item.inner_attrs:
                write_spaced(a.raw, out)
            emit_items(ctx, item.members, True, out)
            out += " }"
        else:
            write_spaced(item.raw, out)


def contract_with_pinned(src: String, has_crate_context: Bool, crate_pinned: Set[String]) raises -> String:
    """Rust `contract_with_pinned(src, crate_pinned)`; `has_crate_context` is `crate_pinned.is_some()`."""
    var tokens = lex(src)
    var parsed = parse_items_block(tokens)
    var inner_attrs = parsed[0].copy()
    var items = parsed[1].copy()
    var analysis = analyze_file(inner_attrs, items, has_crate_context)
    if has_crate_context:
        for x in crate_pinned:
            analysis.pinned.add(x)
    propagate_pinned(analysis.pinned, analysis.consts)
    var ctx = ScrubCtx(analysis.pinned.copy(), analysis.has_external_mod, has_crate_context)
    var rendered = String()
    for attr in inner_attrs:
        write_spaced(attr.raw, rendered)
    emit_items(ctx, items, False, rendered)
    return rendered + "\n" + _debug_list(ctx.contracts)
