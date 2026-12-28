# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-register/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lists a feature adds itself to, so no central list needs editing.

Upstream declares a distributed slice with `slice!` and adds to it with `register!`, which places
a pointer in a linker section. Mojo 1.3 has no such attribute, so the port uses an explicit
registry instead: a `Slice[T]` owns a `List[Part[T]]`, and the caller adds parts with
`Slice.register(module, items)` (for example from one function that lists every module's items).
`collect` orders parts by module path, so the result does not depend on registration order.

`merge` folds one list into another by item name. Upstream takes `name` and `join` closures; Mojo
1.3 has no closures, so the item type implements the `Mergeable` trait instead.

Upstream's wasm fallback (empty lists) does not apply: the port has no linker section to lose."""


trait Mergeable(Copyable):
    """An item that `merge` can match by name and fold another item into."""

    def key(self) -> String:
        """The name items are matched by."""
        ...

    def join(mut self, other: Self):
        """Fold `other` (same key) into `self`."""
        ...


struct Part[T: Copyable & Deinitable]:
    """One module's contribution to a list."""

    var module: String
    var items: List[Self.T]

    def __init__(out self, module: String, var items: List[Self.T]):
        self.module = module
        self.items = items^


struct Slice[T: Copyable & Deinitable]:
    """An explicit list of `Part`s. Each list is its own value, so same-named lists stay apart."""

    var parts: List[Part[Self.T]]

    def __init__(out self):
        self.parts = List[Part[Self.T]]()

    def register(mut self, module: String, items: List[Self.T]):
        """Adds one module's items to this list."""
        self.parts.append(Part[Self.T](module, items.copy()))


def collect[T: Copyable & Deinitable](parts: List[Part[T]]) -> List[T]:
    """Every part's items: parts by module path, each part's items in its own order."""
    var order = List[Int]()
    for i in range(len(parts)):
        # Insertion sort on module path; stable, so equal paths keep registration order.
        var pos = len(order)
        while pos > 0 and parts[i].module < parts[order[pos - 1]].module:
            pos -= 1
        order.insert(pos, i)
    var out = List[T]()
    for idx in order:
        for item in parts[idx].items:
            out.append(item.copy())
    return out^


def merge[T: Mergeable & Deinitable](own: List[T], more: List[T]) -> List[T]:
    """`own` with `more` folded in by name: an item named like one of `own` joins it, any other is
    new and goes before `own`'s last item (the list's footer)."""
    var body = List[T]()
    var footer = List[T]()
    var n = len(own)
    for i in range(n):
        if i + 1 < n:
            body.append(own[i].copy())
        else:
            footer.append(own[i].copy())
    for m in more:
        var key = m.key()
        var done = False
        for i in range(len(body)):
            if body[i].key() == key:
                body[i].join(m)
                done = True
                break
        if not done and len(footer) > 0 and footer[0].key() == key:
            footer[0].join(m)
            done = True
        if not done:
            body.append(m.copy())
    for f in footer:
        body.append(f.copy())
    return body^
