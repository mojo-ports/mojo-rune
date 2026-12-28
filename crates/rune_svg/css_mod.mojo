# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG CSS cascade: <style> blocks, inline style="...", presentation attributes, !important,
specificity ordering, and the rule index that narrows candidates by the rightmost compound.

Cascade priority (lowest -> highest):
1. Presentation attributes on the element
2. Normal <style> rules sorted by (specificity, source_order)
3. Normal inline style="..." declarations
4. !important <style> rules sorted by (specificity, source_order)
5. !important inline style="..." declarations
"""

from rune_svg.css_color import parse_color
from rune_svg.css_parse import (
    SheetBudget,
    StyleRule,
    check_inline_style_len,
    parse_stylesheet,
    strip_css_comments,
    validate_inline_style_budget,
    visit_declarations_list,
)
from rune_svg.css_props import NO_PROP, PROP_COUNT, prop_from_name, prop_from_name_ascii_case_insensitive
from rune_svg.css_selector import ElementKey, selector_matches
from rune_svg.limits import (
    CompileBudget,
    MAX_TOTAL_INLINE_STYLE_BYTES,
    MAX_TOTAL_INLINE_STYLE_DECLARATIONS,
)
from rune_svg.svg_bytes import eq_ignore_ascii_case, is_blank, is_ascii_ws, split_ascii_ws, trim, find_str
from rune_svg.xml_mod import XmlDoc
from rune_svg.xml_types import NodeId, NS_SVG


def _bit(id: Int) -> UInt64:
    return UInt64(1) << UInt64(id)


struct ResolvedProps(Copyable, Movable):
    """Winning CSS/presentation property map for one element."""

    var mask: UInt64
    var vals: List[String]

    def __init__(out self):
        self.mask = 0
        self.vals = List[String]()
        for _ in range(PROP_COUNT):
            self.vals.append(String(""))

    def clear(mut self):
        self.mask = 0
        for i in range(PROP_COUNT):
            self.vals[i] = String("")

    def set(mut self, id: Int, val: String):
        self.mask = self.mask | _bit(id)
        self.vals[id] = val

    def has(self, id: Int) -> Bool:
        return (self.mask & _bit(id)) != 0

    def get(self, id: Int) -> Optional[String]:
        if not self.has(id):
            return None
        return Optional(self.vals[id])


struct RuleIndex(Copyable, Movable):
    """Partitions each matchable rule into its narrowest rightmost-compound bucket."""

    var by_id: Dict[String, List[Int]]
    var by_class: Dict[String, List[Int]]
    var by_tag: Dict[String, List[Int]]
    var universal: List[Int]

    def __init__(out self):
        self.by_id = Dict[String, List[Int]]()
        self.by_class = Dict[String, List[Int]]()
        self.by_tag = Dict[String, List[Int]]()
        self.universal = List[Int]()

    @staticmethod
    def build(rules: List[StyleRule]) raises -> RuleIndex:
        var index = RuleIndex()
        for idx in range(len(rules)):
            var rule = rules[idx].copy()
            var nparts = len(rule.selector.parts)
            if nparts == 0:
                continue
            var last = rule.selector.parts[nparts - 1].copy()
            var any_unsupported = False
            for p in rule.selector.parts:
                if p.unsupported:
                    any_unsupported = True
            if last.unsupported or any_unsupported:
                continue
            if len(last.ids) > 0:
                _insert_bucket(index.by_id, last.ids[0], idx)
            elif len(last.classes) > 0:
                _insert_bucket(index.by_class, last.classes[0], idx)
            elif last.has_tag:
                _insert_bucket(index.by_tag, last.tag, idx)
            else:
                index.universal.append(idx)
        return index^

    def is_empty(self) -> Bool:
        return (
            len(self.by_id) == 0
            and len(self.by_class) == 0
            and len(self.by_tag) == 0
            and len(self.universal) == 0
        )

    def collect_candidates(
        self, target: ElementKey, mut candidates: List[Int], mut budget: CompileBudget
    ) raises:
        candidates.clear()
        var needs_sort = False
        var needs_dedup = False

        if target.has_id and target.id.byte_length() > 0 and len(self.by_id) > 0 and target.id in self.by_id:
            var bucket = self.by_id[target.id].copy()
            budget.charge_css_work(len(bucket))
            _append_bucket(candidates, bucket, needs_sort)

        if target.has_class and target.class_.byte_length() > 0 and len(self.by_class) > 0:
            var cls = target.class_
            var has_ws = False
            for b in cls.as_bytes():
                if is_ascii_ws(b):
                    has_ws = True
            if has_ws:
                var seen = List[UInt64]()
                for _ in range(16):
                    seen.append(0)
                for tok in split_ascii_ws(cls):
                    budget.charge_css_work(1)
                    if tok not in self.by_class:
                        continue
                    var bucket = self.by_class[tok].copy()
                    if len(bucket) == 0:
                        continue
                    var first = bucket[0]
                    budget.charge_css_work(len(bucket))
                    var word = first >> 6
                    if word < 16:
                        var bit = UInt64(1) << UInt64(first & 63)
                        if (seen[word] & bit) != 0:
                            continue
                        seen[word] = seen[word] | bit
                    else:
                        needs_dedup = True
                    _append_bucket(candidates, bucket, needs_sort)
            else:
                budget.charge_css_work(1)
                if cls in self.by_class:
                    var bucket = self.by_class[cls].copy()
                    budget.charge_css_work(len(bucket))
                    _append_bucket(candidates, bucket, needs_sort)

        if len(self.by_tag) > 0 and target.tag in self.by_tag:
            var bucket = self.by_tag[target.tag].copy()
            budget.charge_css_work(len(bucket))
            _append_bucket(candidates, bucket, needs_sort)

        if len(self.universal) > 0:
            budget.charge_css_work(len(self.universal))
            var uni = self.universal.copy()
            _append_bucket(candidates, uni, needs_sort)

        if needs_sort or needs_dedup:
            _sort_ints(candidates)
            if needs_dedup:
                var out = List[Int]()
                for v in candidates:
                    if len(out) == 0 or out[len(out) - 1] != v:
                        out.append(v)
                candidates = out^


def _insert_bucket(mut map: Dict[String, List[Int]], key: String, rule_idx: Int) raises:
    if key in map:
        var bucket = map[key].copy()
        bucket.append(rule_idx)
        map[key] = bucket^
    else:
        var bucket = List[Int]()
        bucket.append(rule_idx)
        map[key] = bucket^


def _append_bucket(mut candidates: List[Int], bucket: List[Int], mut needs_sort: Bool):
    if len(bucket) == 0:
        return
    if len(candidates) > 0 and candidates[len(candidates) - 1] >= bucket[0]:
        needs_sort = True
    for v in bucket:
        candidates.append(v)


def _sort_ints(mut xs: List[Int]):
    for i in range(1, len(xs)):
        var v = xs[i]
        var j = i - 1
        while j >= 0 and xs[j] > v:
            xs[j + 1] = xs[j]
            j -= 1
        xs[j + 1] = v


struct Stylesheet(Copyable, Movable):
    """Parsed document stylesheet collected from all SVG <style> elements."""

    var rules: List[StyleRule]
    var index: RuleIndex
    var total_inline_bytes: Int
    var total_inline_decls: Int

    def __init__(out self):
        self.rules = List[StyleRule]()
        self.index = RuleIndex()
        self.total_inline_bytes = 0
        self.total_inline_decls = 0

    @staticmethod
    def from_doc(doc: XmlDoc, mut budget: CompileBudget) raises -> Stylesheet:
        """Collects and parses all <style> blocks, plus validates combined inline budgets."""
        var sheet = Stylesheet()
        var sheet_budget = SheetBudget.new()
        var inline_budget = SheetBudget.new()
        for id in range(len(doc.nodes)):
            var tag = doc.element_tag(id)
            if tag[0] and tag[1] == NS_SVG:
                if tag[2] == "style":
                    var is_css = True
                    var ty = doc.attr(id, "type")
                    if ty:
                        var t = trim(ty.value())
                        is_css = t.byte_length() == 0 or eq_ignore_ascii_case(t, "text/css")
                    if is_css:
                        var text = doc.collect_text(id, budget.max_bytes)
                        parse_stylesheet(text, sheet.rules, sheet_budget)
                var inline = doc.attr(id, "style")
                if inline:
                    var s = inline.value()
                    sheet.total_inline_bytes += s.byte_length()
                    if sheet.total_inline_bytes > MAX_TOTAL_INLINE_STYLE_BYTES:
                        raise Error(
                            "SVG inline styles exceed maximum combined size of "
                            + String(MAX_TOTAL_INLINE_STYLE_BYTES)
                            + " bytes"
                        )
                    var decl_count = validate_inline_style_budget(s, inline_budget)
                    sheet.total_inline_decls += decl_count
                    if sheet.total_inline_decls > MAX_TOTAL_INLINE_STYLE_DECLARATIONS:
                        raise Error(
                            "SVG inline styles exceed maximum combined count of "
                            + String(MAX_TOTAL_INLINE_STYLE_DECLARATIONS)
                            + " declarations"
                        )
        if len(sheet.rules) > 0:
            sheet.index = RuleIndex.build(sheet.rules)
        return sheet^

    def resolve_props(
        self, doc: XmlDoc, ancestors: List[NodeId], mut budget: CompileBudget
    ) raises -> ResolvedProps:
        var out = ResolvedProps()
        self.resolve_props_into(doc, ancestors, budget, out)
        return out^

    def resolve_props_into(
        self,
        doc: XmlDoc,
        ancestors: List[NodeId],
        mut budget: CompileBudget,
        mut out: ResolvedProps,
    ) raises:
        """Resolves the winning properties for ancestors[-1] into out."""
        out.clear()
        if len(ancestors) == 0:
            return
        var node = ancestors[len(ancestors) - 1]

        var has_id = False
        var elem_id = String("")
        var has_class = False
        var elem_class = String("")
        var has_inline = False
        var inline_style = String("")
        for a in doc.attrs_of(node):
            if a.ns != NS_SVG:
                continue
            var local = doc.str(a.local)
            if local == "style":
                if not has_inline:
                    has_inline = True
                    inline_style = doc.str(a.value)
            elif local == "id":
                if not has_id:
                    has_id = True
                    elem_id = doc.str(a.value)
            elif local == "class":
                if not has_class:
                    has_class = True
                    elem_class = doc.str(a.value)
            else:
                var pid = prop_from_name(local)
                if pid != NO_PROP:
                    out.set(pid, doc.str(a.value))

        if has_inline and is_blank(inline_style):
            has_inline = False
        if len(self.rules) == 0 and not has_inline:
            return

        var matched = List[Int]()
        var etag = doc.element_tag(node)
        if len(self.rules) > 0 and not self.index.is_empty() and etag[0]:
            var target = ElementKey(etag[2], has_id, elem_id, has_class, elem_class)
            var candidates = List[Int]()
            self.index.collect_candidates(target, candidates, budget)
            for idx in candidates:
                var rule = self.rules[idx].copy()
                if selector_matches(rule.selector, doc, ancestors, target, budget):
                    budget.charge_css_work(len(rule.declarations))
                    matched.append(idx)

        # Order by (specificity, source_order); source_order is unique so the order is total.
        _sort_matched(matched, self.rules)

        var has_important_rule_decl = False
        for idx in matched:
            for d in self.rules[idx].declarations:
                if d.important:
                    has_important_rule_decl = True
                elif d.prop != NO_PROP:
                    out.set(d.prop, d.value)

        var inline_important_mask: UInt64 = 0
        if has_inline:
            check_inline_style_len(inline_style)
            var local_budget = SheetBudget.new()
            var body = inline_style
            if find_str(inline_style, "/*", 0) >= 0:
                body = strip_css_comments(inline_style)
            var decls = visit_declarations_list(body, True, local_budget)
            for d in decls:
                var id = prop_from_name_ascii_case_insensitive(d.prop)
                if id == NO_PROP:
                    continue
                var bit = _bit(id)
                if d.important:
                    inline_important_mask = inline_important_mask | bit
                    out.set(id, d.value)
                elif (inline_important_mask & bit) == 0:
                    out.set(id, d.value)
            budget.charge_inline_style(inline_style.byte_length(), len(decls))

        if has_important_rule_decl:
            for idx in matched:
                for d in self.rules[idx].declarations:
                    if d.important and d.prop != NO_PROP and (inline_important_mask & _bit(d.prop)) == 0:
                        out.set(d.prop, d.value)


def _spec_less(a: StyleRule, b: StyleRule) -> Bool:
    if a.selector.spec0 != b.selector.spec0:
        return a.selector.spec0 < b.selector.spec0
    if a.selector.spec1 != b.selector.spec1:
        return a.selector.spec1 < b.selector.spec1
    if a.selector.spec2 != b.selector.spec2:
        return a.selector.spec2 < b.selector.spec2
    return a.source_order < b.source_order


def _sort_matched(mut matched: List[Int], rules: List[StyleRule]):
    for i in range(1, len(matched)):
        var v = matched[i]
        var j = i - 1
        while j >= 0 and _spec_less(rules[v], rules[matched[j]]):
            matched[j + 1] = matched[j]
            j -= 1
        matched[j + 1] = v
