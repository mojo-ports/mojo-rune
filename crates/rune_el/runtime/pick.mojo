# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/pick.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Point picking results and options (`Picked`, `Pick`).

Not ported: `Picked.data` (type-erased `El::data` values, `ElData`, not ported yet) and the
`Runtime::element_at*` entry points, which need the runtime tree.
"""
from rune_el.runtime.node_pack.path import NodePath
from rune_el.shared_types_86_5 import NodeKey, F4

comptime F2 = SIMD[DType.float32, 2]


struct Pick(Copyable, Equatable, ImplicitlyCopyable):
    """Options for `Runtime::element_at_with` and its siblings. `Pick()` is `element_at`'s behaviour.

    Builder methods return a new value. Fields are private (`_transparent` and so on)."""

    var _transparent: Bool
    var _interactive: Bool
    var _drop_targets: Bool

    def __init__(out self):
        self._transparent = False
        self._interactive = False
        self._drop_targets = False

    def transparent(self, on: Bool) -> Pick:
        """Also find elements whose own or inherited opacity is 0. Has no effect when
        `interactive` or `drop_targets` is set."""
        var p = self
        p._transparent = on
        return p

    def interactive(self, on: Bool) -> Pick:
        """Only find interactive hit targets (pointer, press, drag, focus or selectable-text input
        on the last frame)."""
        var p = self
        p._interactive = on
        return p

    def drop_targets(self, on: Bool) -> Pick:
        """Only find drop targets (elements with drop callbacks or observers)."""
        var p = self
        p._drop_targets = on
        return p

    def is_transparent(self) -> Bool:
        return self._transparent

    def is_interactive(self) -> Bool:
        return self._interactive

    def is_drop_targets(self) -> Bool:
        return self._drop_targets

    def __eq__(self, other: Self) -> Bool:
        return (
            self._transparent == other._transparent
            and self._interactive == other._interactive
            and self._drop_targets == other._drop_targets
        )

    def __ne__(self, other: Self) -> Bool:
        return not self.__eq__(other)


struct Picked(Copyable, Movable):
    """An element `Runtime::element_at` found. Equality compares identity (path and key) only,
    ignoring the queried geometry."""

    var _path: NodePath
    var _key: NodeKey
    var _rect: F4
    var _local: F2

    def __init__(out self, var path: NodePath, var key: NodeKey, rect: F4, local: F2):
        self._path = path^
        self._key = key^
        self._rect = rect
        self._local = local

    def path(self) -> String:
        """Its path in the element tree."""
        return self._path.as_str()

    def key(self) -> Optional[String]:
        """Its key, if it has one."""
        return self._key.as_deref()

    def rect(self) -> F4:
        """Its drawn rect [x, y, w, h] in window points as of the last frame."""
        return self._rect

    def local(self) -> F2:
        """The queried point in this element's own layout points."""
        return self._local

    def same_element(self, other: Self) -> Bool:
        """Upstream `PartialEq`: same path and same key."""
        return self._path.as_str() == other._path.as_str() and self._key == other._key
