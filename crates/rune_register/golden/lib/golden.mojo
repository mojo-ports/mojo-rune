# Golden driver: prints collect/merge results from the Mojo port in the same format as rust/src/main.rs.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-register/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_register.lib import Mergeable, Part, collect, merge


@fieldwise_init
struct Item(Copyable, ImplicitlyCopyable, Mergeable):
    var name: String
    var n: UInt32

    def key(self) -> String:
        return self.name

    def join(mut self, other: Self):
        self.n += other.n


def _names(items: List[Item]) -> String:
    var s = String("")
    for it in items:
        s += it.name + "=" + String(it.n) + ";"
    return s


def main() raises:
    var b: List[Item] = [Item("b1", 0), Item("b2", 0)]
    var a: List[Item] = [Item("a1", 0)]
    var parts = List[Part[Item]]()
    parts.append(Part[Item]("app::b", b^))
    parts.append(Part[Item]("app::a", a^))
    print("collect order: " + _names(collect(parts)))
    print("collect empty: " + _names(collect(List[Part[Item]]())))

    var own: List[Item] = [Item("one", 1), Item("two", 2), Item("footer", 9)]
    var more: List[Item] = [Item("two", 20), Item("new", 5)]
    print("merge join: " + _names(merge(own, more)))

    print("merge empty own: " + _names(merge(List[Item](), [Item("x", 0)])))

    var own3: List[Item] = [Item("one", 1), Item("footer", 9)]
    var more3: List[Item] = [Item("footer", 10), Item("new", 5), Item("footer", 20)]
    print("merge footer: " + _names(merge(own3, more3)))

    var own4: List[Item] = [Item("footer", 1), Item("mid", 2), Item("footer", 9)]
    var more4: List[Item] = [Item("footer", 10), Item("new", 3)]
    print("merge dup footer: " + _names(merge(own4, more4)))

    var own5: List[Item] = [Item("footer", 9)]
    var more5: List[Item] = [Item("first", 1), Item("footer", 10), Item("second", 2)]
    print("merge sole footer: " + _names(merge(own5, more5)))
    print("merge only footer: " + _names(merge(own5, [Item("footer", 4)])))
