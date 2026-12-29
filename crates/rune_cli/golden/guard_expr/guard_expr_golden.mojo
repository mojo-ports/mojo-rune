# Golden driver: prints the same lines as golden/guard_expr/main.rs (upstream guard/{lex,expr,parse}.rs)
# for the snippets in cases.txt (argv[1]), one snippet per line.
from std.pathlib import Path
from std.sys import argv
from rune_cli.`guard`.expr import (
    is_const_generic_scalar,
    is_forbidden_const_type,
    is_pure_const_expr,
    is_value_type,
    scrub_constructor_expr,
)
from rune_cli.`guard`.lex import Token, lex, render_tokens
from rune_cli.`guard`.parse import (
    Attr,
    Item,
    ITEM_CONST,
    ITEM_FN,
    ITEM_IMPL,
    ITEM_MOD,
    ITEM_USE,
    inert,
    parse_items_block,
)


def _b(v: Bool) -> String:
    return "true" if v else "false"


def _indent(depth: Int) -> String:
    var s = String()
    for _ in range(depth):
        s += "  "
    return s


def _attrs(attrs: List[Attr], depth: Int):
    print(_indent(depth) + "attrs " + String(len(attrs)) + " inert=" + _b(inert(attrs)))


def _describe(item: Item, depth: Int):
    var ind = _indent(depth)
    if item.kind == ITEM_MOD:
        print(ind + "mod header=[" + render_tokens(item.header) + "] body=" + _b(item.has_body))
        _attrs(item.attrs, depth + 1)
        if item.has_body:
            _attrs(item.inner_attrs, depth + 1)
            for i in range(len(item.members)):
                _describe(item.members[i], depth + 1)
    elif item.kind == ITEM_USE:
        print(ind + "use tree=[" + render_tokens(item.tree) + "]")
        _attrs(item.attrs, depth + 1)
    elif item.kind == ITEM_FN:
        print(
            ind
            + "fn ident="
            + item.ident
            + " const="
            + _b(item.is_const)
            + " header=["
            + render_tokens(item.header)
            + "] sig=["
            + render_tokens(item.sig_tokens)
            + "] body=["
            + render_tokens(item.body)
            + "]"
        )
        _attrs(item.attrs, depth + 1)
    elif item.kind == ITEM_IMPL:
        print(
            ind
            + "impl has_trait="
            + _b(item.has_trait)
            + " header=["
            + render_tokens(item.header)
            + "] members="
            + String(len(item.members))
        )
        _attrs(item.attrs, depth + 1)
        _attrs(item.inner_attrs, depth + 1)
        for i in range(len(item.members)):
            _describe(item.members[i], depth + 1)
    elif item.kind == ITEM_CONST:
        var scrub = String("none")
        var sc = scrub_constructor_expr(item.expr)
        if sc:
            scrub = "[" + render_tokens(sc.value()) + "]"
        print(
            ind
            + "const ident="
            + item.ident
            + " vis="
            + _b(item.is_visible)
            + " generics="
            + _b(item.has_generics)
            + " gen=["
            + render_tokens(item.generics)
            + "] ty=["
            + render_tokens(item.ty)
            + "] value_type="
            + _b(is_value_type(item.ty))
            + " forbidden="
            + _b(is_forbidden_const_type(item.ty))
            + " scalar="
            + _b(is_const_generic_scalar(item.ty))
            + " expr=["
            + render_tokens(item.expr)
            + "] pure="
            + _b(is_pure_const_expr(item.expr, False))
            + " scrub="
            + scrub
        )
        _attrs(item.attrs, depth + 1)
    else:
        print(ind + "other [" + render_tokens(item.raw) + "]")


def _case(n: Int, src: String):
    print("case " + String(n))
    try:
        var toks = lex(src)
        try:
            var parsed = parse_items_block(toks)
            _attrs(parsed[0], 0)
            print("items " + String(len(parsed[1])))
            for i in range(len(parsed[1])):
                _describe(parsed[1][i], 1)
        except e:
            print("parse-err " + String(e))
    except e:
        print("lex-err " + String(e))


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var lines = text.split("\n")
    var n = len(lines)
    if n > 0 and lines[n - 1] == "":
        n -= 1
    for i in range(n):
        _case(i, String(lines[i]))
