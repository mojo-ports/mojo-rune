# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/multi_caret_tests.rs
# (test large_25k_line_multi_caret_splice_and_wrapped_occurrences_match_reference, plain-text half).
# Ported: 25,000-line plain TextEdit with 1,000 wrapped add_next_occurrence carets, one multi-caret
# insert (one undo step), content revision bump, undo/redo caret restore.
# Not covered here: last_edit and apply_multi_replace on plain TextEdit are tested in
# test_plain_last_edit.mojo. Multi-caret typing still applies through _replace_all.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.single_line import TextEdit


def _pad5(i: Int) -> String:
    var digits = String(i)
    var zeros = String()
    for _ in range(5 - digits.byte_length()):
        zeros += "0"
    return zeros + digits


def _count(hay: String, needle: String) -> Int:
    var h = hay.as_bytes()
    var n = needle.as_bytes()
    var count = 0
    var at = 0
    while at + len(n) <= len(h):
        var hit = True
        for k in range(len(n)):
            if h[at + k] != n[k]:
                hit = False
                break
        if hit:
            count += 1
            at += len(n)
        else:
            at += 1
    return count


def _same_carets(a: List[Tuple[Int, Int]], b: List[Tuple[Int, Int]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def test_plain_25k_line_multi_caret_splice_and_undo() raises:
    # 25,000 lines "lNNNNN " followed by "tok" on every 25th line (1,000 tokens) or "---".
    var big = String()
    var toks = List[Tuple[Int, Int]]()
    for i in range(25000):
        if i > 0:
            big += "\n"
        big += "l" + _pad5(i) + " "
        if i % 25 == 0:
            var ts = big.byte_length()
            big += "tok"
            toks.append((ts, big.byte_length()))
        else:
            big += "---"
    assert_equal(len(toks), 1000)

    var plain = TextEdit(big.copy())
    plain.set_selection(toks[500][0], toks[500][1])
    for _ in range(999):
        assert_true(plain.add_next_occurrence())
    assert_false(plain.add_next_occurrence())
    var orig_carets = plain.carets()
    assert_equal(len(orig_carets), 1000)

    var rev_before = plain.content_revision()
    plain.insert("TOKEN_é")
    assert_equal(plain.content_revision(), rev_before + 1)
    assert_false("tok" in plain.text)
    assert_equal(_count(plain.text, "TOKEN_é"), 1000)

    plain.undo()
    assert_true(plain.text == big)
    assert_true(_same_carets(plain.carets(), orig_carets))
    plain.redo()
    assert_equal(_count(plain.text, "TOKEN_é"), 1000)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
