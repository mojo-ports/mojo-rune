# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-register/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_register.lib import Mergeable, Part, collect, merge


@fieldwise_init
struct Item(Copyable, ImplicitlyCopyable, Mergeable):
    var name: String
    var n: UInt32

    def key(self) -> String:
        return self.name

    def join(mut self, other: Self):
        self.n += other.n


def _part(module: String, var items: List[Item]) -> Part[Item]:
    return Part[Item](module, items^)


def _names(items: List[Item]) -> String:
    var s = String("")
    for it in items:
        s += it.name + ";"
    return s


def _pair(name: String, n: UInt32) -> Item:
    return Item(name, n)


def test_orders_by_module_then_own_order() raises:
    var b: List[Item] = [_pair("b1", 0), _pair("b2", 0)]
    var a: List[Item] = [_pair("a1", 0)]
    var parts = List[Part[Item]]()
    parts.append(_part("app::b", b^))
    parts.append(_part("app::a", a^))
    assert_equal(_names(collect(parts)), "a1;b1;b2;")


def test_empty_slice_is_empty() raises:
    var parts = List[Part[Item]]()
    assert_true(len(collect(parts)) == 0)


def test_merge_joins_by_name_and_keeps_footer_last() raises:
    var own: List[Item] = [_pair("one", 1), _pair("two", 2), _pair("footer", 9)]
    var more: List[Item] = [_pair("two", 20), _pair("new", 5)]
    var out = merge(own, more)
    assert_equal(_names(out), "one;two;new;footer;")
    assert_equal(out[1].n, UInt32(22))
    assert_equal(out[3].n, UInt32(9))


def test_merge_into_empty_own() raises:
    var own = List[Item]()
    var more: List[Item] = [_pair("x", 1)]
    var out = merge(own, more)
    assert_equal(_names(out), "x;")
    assert_equal(out[0].n, UInt32(1))


def test_merge_joins_matching_footer_item_without_duplicating() raises:
    var own: List[Item] = [_pair("one", 1), _pair("footer", 9)]
    var more: List[Item] = [_pair("footer", 10), _pair("new", 5), _pair("footer", 20)]
    var out = merge(own, more)
    assert_equal(_names(out), "one;new;footer;")
    assert_equal(out[2].n, UInt32(39))

    # When `own` already has an earlier item named like the footer, `more` joins that first match
    # and the footer stays intact.
    var dup_own: List[Item] = [_pair("footer", 1), _pair("mid", 2), _pair("footer", 9)]
    var dup_more: List[Item] = [_pair("footer", 10), _pair("new", 3)]
    var dup_out = merge(dup_own, dup_more)
    assert_equal(_names(dup_out), "footer;mid;new;footer;")
    assert_equal(dup_out[0].n, UInt32(11))
    assert_equal(dup_out[3].n, UInt32(9))


def test_merge_into_single_item_own_joins_and_inserts_before_sole_footer() raises:
    var own: List[Item] = [_pair("footer", 9)]
    var more: List[Item] = [_pair("first", 1), _pair("footer", 10), _pair("second", 2)]
    var out = merge(own, more)
    assert_equal(_names(out), "first;second;footer;")
    assert_equal(out[2].n, UInt32(19))

    var only_footer_more: List[Item] = [_pair("footer", 4)]
    var only_footer = merge(own, only_footer_more)
    assert_equal(_names(only_footer), "footer;")
    assert_equal(only_footer[0].n, UInt32(13))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
