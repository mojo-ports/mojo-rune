# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/memo/key.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Memo key types: the key conversion (`IntoMemoKey`), `DigestKey` and `EntryKey`.

Deviations from the Rust module:
- `IntoMemoKey` has one implementation shape: every key is an owned `String`. The Rust impls
  for `&str`, `Cow`, `Arc<str>` and `Box<str>` all become `String`, and the `Rc<str>` sharing
  that `try_into_rc_str` preserves (pointer identity) is not modelled. Keys are compared by
  value, so the layout rule (pointer identity) reduces to value equality.
- `MemoKeySlot` (a type-erased one-shot slot) is not needed without trait objects, so the key is
  passed directly.
"""


def memo_key_str(key: String) -> String:
    """`IntoMemoKey::memo_key_str` / `into_rc_str`: the key as an owned string."""
    return key.copy()


struct DigestKey(Equatable, Movable):
    """Numeric key for a pure-data `cached` entry (`DigestKey`). `scope` is 0 at the root."""

    var scope: UInt64
    var virtual_row: UInt64
    var h1: UInt64
    var h2: UInt64
    var occ: UInt32

    def __init__(
        out self,
        scope: UInt64,
        virtual_row: UInt64,
        h1: UInt64,
        h2: UInt64,
        occ: UInt32,
    ):
        self.scope = scope
        self.virtual_row = virtual_row
        self.h1 = h1
        self.h2 = h2
        self.occ = occ

    def __eq__(self, o: Self) -> Bool:
        return (
            self.scope == o.scope
            and self.virtual_row == o.virtual_row
            and self.h1 == o.h1
            and self.h2 == o.h2
            and self.occ == o.occ
        )

    def __ne__(self, o: Self) -> Bool:
        return not self.__eq__(o)


struct EntryKey(Equatable, Movable):
    """Identifies an entry in `entries` (named memo or region) or `digest_entries` (`cached`).

    Named keys carry the internal `\\0`-prefixed scope segments of the Rust module.
    """

    var is_named: Bool
    var name: String
    var digest: DigestKey

    def __init__(out self, name: String):
        """A `Named` key."""
        self.is_named = True
        self.name = name.copy()
        self.digest = DigestKey(0, 0, 0, 0, 0)

    def __init__(out self, var digest: DigestKey):
        """A `Digest` key."""
        self.is_named = False
        self.name = String()
        self.digest = digest^

    def sort_len(self) -> Int:
        """Byte length of a named key; 0 for a digest key."""
        if self.is_named:
            return len(self.name.as_bytes())
        return 0

    def __eq__(self, o: Self) -> Bool:
        if self.is_named != o.is_named:
            return False
        if self.is_named:
            return self.name == o.name
        return self.digest == o.digest

    def __ne__(self, o: Self) -> Bool:
        return not self.__eq__(o)
