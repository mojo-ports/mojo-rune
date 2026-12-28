# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/graph/lenient_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The two lenient-rule tests. The Rust `Words` parser is a test-only `Lenient` implementation.
Its `read_statement` accepts ASCII letters, digits, braces and spaces only (Rust
`char::is_alphanumeric` also accepts non-ASCII letters); the test inputs are ASCII."""
from std.testing import TestSuite, assert_equal, assert_true
from rune_mermaid.error import ParseFail
from rune_mermaid.graph.lenient import Lenient, Reader


def _is_alnum_byte(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


struct Words(Lenient):
    """Keeps statements that are words; anything else doesn't read, after adding a junk item."""

    var items: List[String]
    var limit_count: Int

    def __init__(out self, limit: Int):
        self.items = List[String]()
        self.limit_count = limit

    def mark(self) -> Int:
        return len(self.items)

    def undo(mut self, mark: Int):
        while len(self.items) > mark:
            _ = self.items.pop()

    def read_statement(mut self, s: String) -> Bool:
        self.items.append(s)
        if s.startswith("!"):
            return False
        for b in s.as_bytes():
            if not (_is_alnum_byte(b) or b == 123 or b == 125 or b == 32):
                return False
        return True

    def limit(self) -> Optional[ParseFail]:
        if self.limit_count > 0 and len(self.items) > self.limit_count:
            return ParseFail(0, self.limit_count, String("items"))
        return None


def _read(src: List[String], limit: Int) -> Tuple[Optional[ParseFail], List[String]]:
    var r = Reader()
    var p = Words(limit)
    for idx in range(len(src)):
        var fail = r.read(p, idx + 1, src[idx])
        if fail:
            return (fail^, p.items.copy())
    return (None, p.items.copy())


def test_an_unreadable_statement_is_undone_with_its_body_and_the_bodies_inside_it() raises:
    var src: List[String] = ["a", "!bad {", "inner {", "x", "}", "y", "}", "b", "!also bad", "c"]
    var got = _read(src, 0)
    assert_true(not got[0])
    var want: List[String] = ["a", "b", "c"]
    assert_equal(len(got[1]), len(want))
    for k in range(len(want)):
        assert_equal(got[1][k], want[k])


def test_past_the_bounds_the_whole_diagram_stays_source() raises:
    var src: List[String] = ["a", "b", "!c", "d"]
    var got = _read(src, 2)
    assert_true(Bool(got[0]))
    var fail = got[0].value().copy()
    assert_equal(fail.kind, 0)
    assert_equal(fail.limit, 2)
    assert_equal(fail.item_kind, "items")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
