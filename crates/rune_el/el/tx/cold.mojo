# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/cold.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port: `TxCold` holds only `keyed_wakes` so far. Upstream's other fields (scrolls, flights,
# clipboard, window chrome, menus, trace, and so on) are not ported; see el/tx/__init__.mojo.
# `Tx` boxes a `TxCold` (as `Optional`) the first time a keyed wake is requested.
"""`TxCold`: the requests few handlers make, kept out of `Tx` until one is asked for."""

from rune_el.el.tx.wake import KeyedWake, KeyedWakeOp, WakeKey


struct TxCold(Copyable, Defaultable, Movable):
    """Rarely requested handler outputs, boxed on demand by `Tx`."""

    var keyed_wakes: List[KeyedWake]

    def __init__(out self):
        self.keyed_wakes = List[KeyedWake]()

    def set_keyed_wake(mut self, key: WakeKey, var op: KeyedWakeOp):
        """Replaces the op armed under `key` in place, or appends a new entry. Keeps one entry per key."""
        for i in range(len(self.keyed_wakes)):
            if self.keyed_wakes[i].key == key:
                self.keyed_wakes[i].op = op^
                return
        self.keyed_wakes.append(KeyedWake(key, op^))
