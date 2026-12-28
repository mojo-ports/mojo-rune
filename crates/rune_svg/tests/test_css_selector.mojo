# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/selector_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# All four Rust tests are ported. The memo assertions use the Mojo FailedMemo (inline bit words plus
# a spill Set) through _memo_mark/_memo_contains, which keep the Rust inline-vs-spill contract.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.compile_defs import ancestor_chain
from rune_svg.css_selector import (
    COMB_CHILD,
    COMB_DESCENDANT,
    COMB_GENERAL,
    COMB_ADJACENT,
    CompoundSelector,
    ElementKey,
    FailedMemo,
    Selector,
    _matches_compound,
    _memo_contains,
    _memo_mark,
    _prev_element_sibling,
    parse_selector,
    selector_matches,
)
from rune_svg.limits import CompileBudget
from rune_svg.xml_mod import XmlDoc
from rune_svg.xml_types import NO_NODE, NodeId


def _key(doc: XmlDoc, node: NodeId) -> ElementKey:
    var tag = doc.element_tag(node)[2]
    var id_opt = doc.attr(node, "id")
    var class_opt = doc.attr(node, "class")
    var has_id = Bool(id_opt)
    var has_class = Bool(class_opt)
    var id = id_opt.value() if has_id else String("")
    var cls = class_opt.value() if has_class else String("")
    return ElementKey(tag, has_id, id, has_class, cls)


def _find_by_id(doc: XmlDoc, want: String) raises -> NodeId:
    for id in range(len(doc.nodes)):
        var node = NodeId(id)
        if doc.element_tag(node)[0]:
            var a = doc.attr(node, "id")
            if a and a.value() == want:
                return node
    raise Error("element with id not found: " + want)


def _ref_ok(
    sel: Selector, doc: XmlDoc, ancestors: List[NodeId], p_idx: Int, cand_anc: Int, cand: NodeId, mut budget: CompileBudget
) raises -> Bool:
    if not _matches_compound(doc, cand, sel.parts[p_idx].copy(), budget):
        return False
    if p_idx == 0:
        return True
    return _ref_step(sel, doc, ancestors, p_idx - 1, cand_anc, cand, budget)


def _ref_step(
    sel: Selector, doc: XmlDoc, ancestors: List[NodeId], p_idx: Int, anc_idx: Int, right_node: NodeId, mut budget: CompileBudget
) raises -> Bool:
    var comb = sel.combinators[p_idx]
    if comb == COMB_CHILD:
        if anc_idx <= 0:
            return False
        return _ref_ok(sel, doc, ancestors, p_idx, anc_idx - 1, ancestors[anc_idx - 1], budget)
    if comb == COMB_DESCENDANT:
        var idx = anc_idx - 1
        while idx >= 0:
            if _ref_ok(sel, doc, ancestors, p_idx, idx, ancestors[idx], budget):
                return True
            idx -= 1
        return False
    if comb == COMB_ADJACENT:
        var prev = _prev_element_sibling(doc, right_node, budget)
        if prev == NO_NODE:
            return False
        return _ref_ok(sel, doc, ancestors, p_idx, anc_idx, prev, budget)
    # COMB_GENERAL
    var cur = _prev_element_sibling(doc, right_node, budget)
    while cur != NO_NODE:
        if _ref_ok(sel, doc, ancestors, p_idx, anc_idx, cur, budget):
            return True
        cur = _prev_element_sibling(doc, cur, budget)
    return False


def _ref_matches(sel: Selector, doc: XmlDoc, ancestors: List[NodeId]) raises -> Bool:
    if len(ancestors) == 0:
        return False
    var elem = ancestors[len(ancestors) - 1]
    var last = len(sel.parts) - 1
    var budget = CompileBudget.root()
    if not _matches_compound(doc, elem, sel.parts[last].copy(), budget):
        return False
    if last == 0:
        return True
    return _ref_step(sel, doc, ancestors, last - 1, len(ancestors) - 1, elem, budget)


def _next_u64(mut seed: UInt64) -> UInt64:
    var x = seed
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    seed = x
    return x


def _build_random_svg(mut seed: UInt64, depth: Int, mut out: String):
    var tags: List[String] = ["g", "a", "rect"]
    var classes: List[String] = ["", "c0", "c1", "c0 c1"]
    var count = 0 if depth == 0 else 1 + Int(_next_u64(seed) % 3)
    for _ in range(count):
        if (_next_u64(seed) & 3) == 0:
            out += "t"
        var tag = tags[Int(_next_u64(seed) % 3)]
        var cls = classes[Int(_next_u64(seed) % 4)]
        out += "<" + tag
        if cls.byte_length() > 0:
            out += " class=\"" + cls + "\""
        if (_next_u64(seed) & 7) == 0:
            out += " data-k=\"v\""
        if depth > 1 and tag != "rect" and (_next_u64(seed) & 1) == 1:
            out += ">"
            _build_random_svg(seed, depth - 1, out)
            out += "</" + tag + ">"
        else:
            out += "/>"


def test_mixed_combinators_and_randomized_trees_match_reference() raises:
    var atoms: List[String] = ["g", "a", "rect", ".c0", ".c1", ".c0.c1", "[data-k=\"v\"]", "*"]
    var combs: List[String] = [" ", " > ", " + ", " ~ "]
    var seed = UInt64(0x243F6A8885A308D3)
    for _ in range(60):
        var svg = String("<svg xmlns=\"http://www.w3.org/2000/svg\">")
        _build_random_svg(seed, 5, svg)
        svg += "</svg>"
        var parse_budget = CompileBudget.root()
        var doc = XmlDoc.parse(svg, parse_budget)
        for _ in range(16):
            var parts = 1 + Int(_next_u64(seed) % 5)
            var raw = String("")
            for p in range(parts):
                if p > 0:
                    raw += combs[Int(_next_u64(seed) % 4)]
                raw += atoms[Int(_next_u64(seed) % 8)]
                if (_next_u64(seed) & 15) == 0:
                    raw += ":first-child"
            var sel_opt = parse_selector(raw)
            assert_true(Bool(sel_opt), "parse " + raw)
            var sel = sel_opt.value().copy()
            for id in range(len(doc.nodes)):
                var node = NodeId(id)
                if not doc.element_tag(node)[0]:
                    continue
                var anc = ancestor_chain(doc, node)
                var budget = CompileBudget.root()
                var got = selector_matches(sel, doc, anc, _key(doc, node), budget)
                var want = _ref_matches(sel, doc, anc)
                assert_equal(got, want, "sel=" + raw + " node=" + String(id))


def test_deep_multi_descendant_scales_linearly_and_spills_past_inline_limits() raises:
    var depth = 90
    var svg = String("<svg xmlns=\"http://www.w3.org/2000/svg\"><g class=\"root\">")
    for _ in range(depth):
        svg += "<g class=\"a b\">"
    svg += "<rect id=\"t\"/>"
    for _ in range(depth + 1):
        svg += "</g>"
    svg += "</svg>"
    var parse_budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, parse_budget)
    var target = _find_by_id(doc, "t")
    var anc = ancestor_chain(doc, target)
    var key = _key(doc, target)
    assert_true(len(anc) > 70)

    var miss = parse_selector(".missing .a .a .a .a rect").value().copy()
    var budget = CompileBudget.root()
    assert_false(selector_matches(miss, doc, anc, key, budget))
    assert_true(budget.css_match_work_used < len(anc) * len(miss.parts) * 4, "excessive work")

    var hit = parse_selector(".root .a .b .a .b rect").value().copy()
    var hit_budget = CompileBudget.root()
    assert_true(selector_matches(hit, doc, anc, key, hit_budget))

    var overlap = parse_selector("svg > .root > .a .b .b rect").value().copy()
    var ov_budget = CompileBudget.root()
    assert_true(selector_matches(overlap, doc, anc, key, ov_budget))

    var long_sel = String(".missing")
    for _ in range(18):
        long_sel += " > .a"
    long_sel += " > rect"
    var parsed_long = parse_selector(long_sel).value().copy()
    assert_equal(len(parsed_long.parts), 20)
    var long_budget = CompileBudget.root()
    assert_false(selector_matches(parsed_long, doc, anc, key, long_budget))
    assert_true(long_budget.css_match_work_used < 64)

    var tight = CompileBudget.root()
    tight.max_css_match_work = 10
    var raised = False
    try:
        _ = selector_matches(miss, doc, anc, key, tight)
    except:
        raised = True
    assert_true(raised, "tight budget must reject")

    var empty_budget = CompileBudget.root()
    var empty_anc = List[NodeId]()
    assert_false(selector_matches(miss, doc, empty_anc, key, empty_budget))
    assert_equal(empty_budget.css_match_work_used, 0)


def test_wide_general_sibling_scales_linearly_and_memo_spill_is_exact() raises:
    var siblings = 120
    var svg = String("<svg xmlns=\"http://www.w3.org/2000/svg\"><g class=\"hit\"/>")
    for i in range(siblings):
        if i % 3 == 0:
            svg += "x"
        svg += "<g class=\"s\"/>"
    svg += "<rect id=\"t\"/></svg>"
    var parse_budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, parse_budget)
    var target = _find_by_id(doc, "t")
    var anc = ancestor_chain(doc, target)
    var key = _key(doc, target)

    var miss = parse_selector(".missing ~ .s ~ .s ~ .s ~ rect").value().copy()
    var budget = CompileBudget.root()
    assert_false(selector_matches(miss, doc, anc, key, budget))
    assert_true(budget.css_match_work_used < siblings * len(miss.parts) * 6, "excessive sibling work")

    var hit = parse_selector(".hit ~ .s ~ .s ~ .s ~ rect").value().copy()
    var hit_budget = CompileBudget.root()
    assert_true(selector_matches(hit, doc, anc, key, hit_budget))

    var memo = FailedMemo()
    var synthetic = List[NodeId]()
    for i in range(70):
        synthetic.append(NodeId(i))
    # Descendant/Child canonicalize the right node onto ancestors[anc_idx]: no spill entry.
    _memo_mark(memo, 0, 63, 999, COMB_DESCENDANT, synthetic)
    assert_true(_memo_contains(memo, 0, 63, 63, COMB_DESCENDANT, synthetic))
    assert_true(_memo_contains(memo, 0, 63, 888, COMB_CHILD, synthetic))
    assert_equal(len(memo.spill), 0)

    # Sibling combinators keep the distinct right node identity (spill).
    _memo_mark(memo, 1, 5, 999, COMB_GENERAL, synthetic)
    assert_true(_memo_contains(memo, 1, 5, 999, COMB_GENERAL, synthetic))
    assert_false(_memo_contains(memo, 1, 5, 5, COMB_GENERAL, synthetic))
    assert_false(_memo_contains(memo, 1, 5, 998, COMB_GENERAL, synthetic))
    assert_true(len(memo.spill) > 0)

    assert_false(_memo_contains(memo, 1, 6, 999, COMB_GENERAL, synthetic))
    _memo_mark(memo, 2, 1, 1, COMB_GENERAL, synthetic)
    assert_true(_memo_contains(memo, 2, 1, 1, COMB_GENERAL, synthetic))
    assert_false(_memo_contains(memo, 2, 2, 1, COMB_GENERAL, synthetic))

    _memo_mark(memo, 0, 64, 64, COMB_DESCENDANT, synthetic)
    assert_true(_memo_contains(memo, 0, 64, 64, COMB_DESCENDANT, synthetic))
    assert_false(_memo_contains(memo, 0, 65, 64, COMB_DESCENDANT, synthetic))
    assert_false(_memo_contains(memo, 0, 0, 0, COMB_DESCENDANT, synthetic))
    _memo_mark(memo, 16, 2, 2, COMB_CHILD, synthetic)
    assert_true(_memo_contains(memo, 16, 2, 2, COMB_CHILD, synthetic))
    assert_false(_memo_contains(memo, 0, 2, 2, COMB_CHILD, synthetic))


def test_use_shadow_ancestors_do_not_collide_across_depths() raises:
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\">"
        + "<g class=\"m\"/><g class=\"p\"/><use id=\"u\" class=\"x\" href=\"#b\"/>"
        + "<g id=\"b\" class=\"x\"><rect id=\"r\" width=\"10\" height=\"10\"/></g></svg>"
    )
    var parse_budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, parse_budget)
    var use_id = _find_by_id(doc, "u")
    var b_id = _find_by_id(doc, "b")
    var r_id = _find_by_id(doc, "r")
    var sel = parse_selector(".x > .m + .p ~ .x rect").value().copy()

    var shadow_anc = List[NodeId]()
    shadow_anc.append(doc.root)
    shadow_anc.append(use_id)
    shadow_anc.append(b_id)
    shadow_anc.append(r_id)
    var budget = CompileBudget.root()
    assert_true(_ref_matches(sel, doc, shadow_anc))
    assert_true(selector_matches(sel, doc, shadow_anc, _key(doc, r_id), budget))

    var direct_anc = List[NodeId]()
    direct_anc.append(doc.root)
    direct_anc.append(b_id)
    direct_anc.append(r_id)
    var direct_budget = CompileBudget.root()
    assert_false(_ref_matches(sel, doc, direct_anc))
    assert_false(selector_matches(sel, doc, direct_anc, _key(doc, r_id), direct_budget))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
