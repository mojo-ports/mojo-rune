# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto/quotes_tests.rs and auto/fast_scan_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the non-budget parts of upstream's Lang::AUTO tests: lifetime and label pairing, quoted
strings, `#[...]` attributes, and the sorted keyword sets.

Not ported (they drive the session's step budget or count Rust scan ops): `assert_one_byte_parity`,
`single_quoted_strings_preempt_within_step_byte_budget...`, `single_quoted_large_inputs...`,
`step_budget_one_byte...`, and the SWAR and scan-op tests (the port has no SWAR scanners).
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_highlights.auto.mod import highlight_auto
from rune_highlights.auto.keywords import build_keyword_table, KW_COUNT, KwSet
from rune_highlights.auto.keywords import plain_tags, control_keywords, builtin_constants, keywords, builtin_types, preproc_directives
from rune_highlights.auto.scan import classify_ident_case



def token_name(id: Int) -> String:
    """Zed capture names of the token ids Lang::AUTO emits (as `auto.rs` asserts them)."""
    if id == 1:
        return "attribute"
    if id == 4:
        return "comment"
    if id == 5:
        return "comment.doc"
    if id == 6:
        return "constant"
    if id == 7:
        return "constant.builtin"
    if id == 14:
        return "function"
    if id == 17:
        return "keyword"
    if id == 18:
        return "keyword.control"
    if id == 22:
        return "label"
    if id == 24:
        return "number"
    if id == 25:
        return "operator"
    if id == 27:
        return "preproc"
    if id == 32:
        return "punctuation.bracket"
    if id == 35:
        return "punctuation.delimiter"
    if id == 44:
        return "string"
    if id == 45:
        return "string.escape"
    if id == 55:
        return "type"
    if id == 58:
        return "variable"
    return "?" + String(id)


def to_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def pairs(src: String) -> List[Tuple[String, String]]:
    """`(text, token name)` for each run of Lang::AUTO over `src`, as the Rust `pairs` helper."""
    var bytes = to_bytes(src)
    var runs = highlight_auto(bytes)
    var out = List[Tuple[String, String]]()
    for r in runs:
        var text = String(unsafe_from_utf8=src.as_bytes()[r.start : r.end])
        out.append((text, token_name(Int(r.token.id))))
    return out^


def has(p: List[Tuple[String, String]], text: String, name: String) -> Bool:
    for item in p:
        if item[0] == text and item[1] == name:
            return True
    return False


def count(p: List[Tuple[String, String]], text: String, name: String) -> Int:
    var n = 0
    for item in p:
        if item[0] == text and item[1] == name:
            n += 1
    return n


def count_kind(p: List[Tuple[String, String]], name: String) -> Int:
    var n = 0
    for item in p:
        if item[1] == name:
            n += 1
    return n


def test_keyword_sets_are_sorted_and_found() raises:
    """Every set is sorted and each word is found in its own set and in no other."""
    var kt = build_keyword_table()
    assert_equal(len(kt.offs), KW_COUNT + 1)
    var sets = List[KwSetPair]()
    sets.append(KwSetPair(plain_tags()))
    sets.append(KwSetPair(control_keywords()))
    sets.append(KwSetPair(builtin_constants()))
    sets.append(KwSetPair(keywords()))
    sets.append(KwSetPair(builtin_types()))
    sets.append(KwSetPair(preproc_directives()))
    for s in range(len(sets)):
        var set = sets[s].set
        for k in range(set.start, set.end):
            var word = List[UInt8]()
            for x in range(kt.offs[k], kt.offs[k + 1]):
                word.append(kt.pool[x])
            assert_equal(kt.find(set, word, 0, len(word)), k)
            if k > set.start:
                assert_true(kt.word_cmp(k - 1, word, 0, len(word)) < 0)


struct KwSetPair(Copyable):
    var set: KwSet

    def __init__(out self, set: KwSet):
        self.set = set


def test_classify_ident_case_rules() raises:
    assert_equal(classify_ident_case(to_bytes("FOO")).id, 6)
    assert_equal(classify_ident_case(to_bytes("FooBar")).id, 55)
    assert_equal(classify_ident_case(to_bytes("fOO")).id, 0)
    assert_equal(classify_ident_case(to_bytes("f")).id, 0)


def test_lifetimes_pair_with_labels_not_strings() raises:
    for c in [
        ("pub fn f<'a, 'b>() {} // don't break 'here'", "// don't break 'here'"),
        ("pub fn f<'a, 'b>()//' !", "//' !"),
    ]:
        var p = pairs(c[0])
        assert_true(has(p, "'a", "label"))
        assert_true(has(p, "'b", "label"))
        assert_true(has(p, c[1], "comment"))
        assert_false(count_kind(p, "string") > 0)


def test_lifetime_bounds_keep_label_state() raises:
    var bounded = "pub fn f<'a: 'b + 'c>(x: &'a str) {} // '!"
    var bp = pairs(bounded)
    assert_equal(count(bp, "'a", "label"), 2)
    assert_equal(count(bp, "'b", "label"), 1)
    assert_equal(count(bp, "'c", "label"), 1)
    assert_true(has(bp, "// '!", "comment"))
    assert_false(count_kind(bp, "string") > 0)


def test_where_clause_and_double_quoted_apostrophe() raises:
    var src = "pub fn f<T>() where T: 'a + 'static { println!(\"'!\"); }"
    var wp = pairs(src)
    assert_true(has(wp, "'a", "label"))
    assert_true(has(wp, "'static", "label"))
    assert_true(has(wp, "\"'!\"", "string"))
    assert_equal(count_kind(wp, "string"), 1)


def test_blockers_reject_pairing_across_tails() raises:
    for c in [
        ("break 'outer; // ' !", "'outer", "// ' !", "comment"),
        ("break 'outer // ' !", "'outer", "// ' !", "comment"),
        ("let x: Foo<T: 'a> = f() /* ' ! */", "'a", "/* ' ! */", "comment"),
        ("let x = 'a, `'`", "'a", "`'`", "string"),
        ("break 'outer -- ' !", "'outer", "-- ' !", "comment"),
        ("break 'outer # ' !", "'outer", "# ' !", "comment"),
    ]:
        var p = pairs(c[0])
        assert_true(has(p, c[1], "label"))
        assert_true(has(p, c[2], c[3]))
        if c[3] != "string":
            assert_false(count_kind(p, "string") > 0)


def test_closing_gt_exits_lifetime_params() raises:
    var ap = pairs("pub fn f<'a>() {} let msg = 'hello world';")
    assert_true(has(ap, "'a", "label"))
    assert_true(has(ap, "'hello world'", "string"))


def test_valid_single_quoted_strings_stay_strings() raises:
    for c in [
        ("let a = 'hello world';", "'hello world'"),
        ("let b = 'http://example.com/';", "'http://example.com/'"),
        ("let s = 'https://example.com/a?b=1#c';", "'https://example.com/a?b=1#c'"),
        ("let c = 'foo--bar';", "'foo--bar'"),
        ("let m = { k: 'hello world' };", "'hello world'"),
    ]:
        var p = pairs(c[0])
        assert_true(has(p, c[1], "string"))


def test_hash_attributes_closed() raises:
    var closed = List[String]()
    closed.append("#[sep(']')]")
    closed.append("#[sep('[')]")
    closed.append("#[sep('\"')]")
    closed.append("#[sep('\\'')]")
    closed.append("#[sep('\\\"')]")
    closed.append("#[sep('\\u{005d}')]")
    closed.append("#[sep(b']')]")
    closed.append("#[sep('é')]")
    closed.append("#![sep(']')]")
    closed.append("#[bound('a)]")
    closed.append("#[bound('a: 'b)]")
    closed.append("#[doc = r\"C:\\dir\\\"]")
    closed.append("#[doc = r#\"has ] and \" quote\"#]")
    closed.append("#[doc = r##\"has \"# and ]\"##]")
    closed.append("#[bytes = br#\"raw ] byte\"#]")
    closed.append("#[cstr = cr#\"raw ] cstr\"#]")
    closed.append("#[cfg(r#type)]")
    closed.append("#[bar\"\\\"\"]")
    closed.append("#[abr\"\\\"\"]")
    closed.append("#[xcr\"\\\"\"]")
    closed.append("#[cfg(/* ] */ unix)]")
    closed.append("#[cfg(/* [ */ unix)]")
    closed.append("#[cfg(/* outer /* ] */ inner ] */ unix)]")
    closed.append("#[cfg(/* \" */ unix)]")
    closed.append("#[cfg(/**/ unix)]")
    for attr in closed:
        var src = attr + " pub fn ok() {}"
        var p = pairs(src)
        assert_true(has(p, attr, "attribute"))
        assert_true(has(p, "pub", "keyword"))
        assert_true(has(p, "ok", "function"))


def test_hash_attribute_longer_than_raw_limit() raises:
    var src = "#[attr = r" + "#" * 256 + "\"]\" ]"
    var tp = pairs(src)
    assert_true(has(tp, src, "attribute"))


def test_hash_attribute_unclosed_falls_back() raises:
    for c in [
        ("#[allow( // ]", "#[allow", "// ]", "comment"),
        ("#[cfg(/* ]", "#[cfg", "/* ]", "comment"),
        ("#[cfg(/* /* */ ]", "#[cfg", "/* /* */ ]", "comment"),
        ("#[cfg(/*/]", "#[cfg", "/*/]", "comment"),
        ("#[doc = r#\"open ]", "#[doc", "r#\"open ]", "string"),
    ]:
        var p = pairs(c[0])
        assert_true(has(p, c[1], "attribute"))
        assert_true(has(p, c[2], c[3]))
        assert_false(has(p, c[0], "attribute"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
