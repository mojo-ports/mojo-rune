# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-register/tests/register.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_register.lib import Mergeable, Slice, collect


@fieldwise_init
struct Item(Copyable, ImplicitlyCopyable, Mergeable):
    var name: String
    var n: UInt32

    def key(self) -> String:
        return self.name

    def join(mut self, other: Self):
        self.n += other.n


@fieldwise_init
struct Tag(Copyable, ImplicitlyCopyable):
    var name: String


def _one(name: String, n: UInt32) -> List[Item]:
    var out = List[Item]()
    out.append(Item(name, n))
    return out^


def _names(items: List[Item]) -> String:
    var s = String("")
    for it in items:
        s += it.name + ";"
    return s


def _names_of(s: Slice[Item]) -> String:
    return _names(collect(s.parts))


def test_registered_parts_are_collected_in_module_order() raises:
    # Registered out of module order on purpose: `collect` sorts by module path.
    var slice = Slice[Item]()
    slice.register("app::two", _one("w", 3))
    var both: List[Item] = [Item("z", 1), Item("y", 2)]
    slice.register("app::one", both)
    slice.register("app::one", List[Item]())
    assert_equal(_names_of(slice), "z;y;w;")


def test_empty_long_and_same_named_slices_stay_isolated() raises:
    var empty = Slice[Item]()
    assert_true(len(collect(empty.parts)) == 0)

    var long_list = Slice[Item]()
    long_list.register("app::one", _one("long-1", 10))
    assert_equal(_names_of(long_list), "long-1;")

    # Two slices with the same name in different modules are separate values.
    var alpha = Slice[Item]()
    alpha.register("app::alpha", _one("alpha", 1))
    var beta = Slice[Item]()
    beta.register("app::beta", _one("beta", 2))
    assert_equal(len(alpha.parts), 1)
    assert_equal(len(beta.parts), 1)
    assert_equal(_names_of(alpha), "alpha;")
    assert_equal(_names_of(beta), "beta;")


def test_slice_parts_iterate_and_shadowed_names_stay_apart() raises:
    var alpha = Slice[Item]()
    alpha.register("app::alpha", _one("alpha", 1))
    var by_val = List[String]()
    for i in range(len(alpha.parts)):
        for item in alpha.parts[i].items:
            by_val.append(item.name)
    assert_equal(len(by_val), 1)
    assert_equal(by_val[0], "alpha")

    var entry = Slice[Item]()
    entry.register("app::shadow", _one("entry", 1))
    var slot = Slice[Item]()
    slot.register("app::shadow", _one("slot", 2))
    var part = Slice[Item]()
    part.register("app::shadow", _one("part", 3))
    assert_equal(_names_of(entry), "entry;")
    assert_equal(_names_of(slot), "slot;")
    assert_equal(_names_of(part), "part;")


def test_empty_registries_collect_nothing() raises:
    # Upstream's wasm build falls back to empty lists; here an unregistered list is the empty case.
    var none = Slice[Item]()
    assert_true(len(collect(none.parts)) == 0)
    var tags = Slice[Tag]()
    var tag_items: List[Tag] = [Tag("nc")]
    tags.register("app::nc", tag_items)
    assert_equal(tags.parts[0].items[0].name, "nc")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
