# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/rare/clone.rs (Clone for ElCold, ElRare).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Clone of the cold element storage.

Upstream writes out-of-line `Clone` bodies (`#[inline(never)]`) that copy every field, with `Rc`-shared parts cloned
by reference count. Here `ElRare` and `ElCold` are `Copyable` value structs, so the copy is the field-by-field copy
and the clone of a nested `ScrollEdges` or `Optional` part is independent of the original.
"""
from rune_el.el.rare import ElCold, ElRare


def clone_el_rare(rare: ElRare) -> ElRare:
    """`Clone for ElRare`."""
    return rare.copy()


def clone_el_cold(cold: ElCold) -> ElCold:
    """`Clone for ElCold`: the `rare` part is cloned too."""
    return cold.copy()
