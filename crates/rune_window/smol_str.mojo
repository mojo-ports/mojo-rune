# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/keyboard/smol_str.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Immutable string for keyboard text.

Upstream stores strings up to 23 bytes inline and larger ones behind an `Arc<str>`. Mojo has no
shared immutable string type in 1.3, so the text is held in a `String` for every length. Inline
capacity is kept as a constant and enforced by `new_inline`, so the error behaviour matches.
"""

from std.hash import Hasher
from std.os import abort

comptime INLINE_CAP = 23


struct SmolStr(Comparable, Copyable, Defaultable, Equatable, Hashable, Writable):
    var text: String

    def __init__(out self):
        self.text = String()

    def __init__(out self, var text: String):
        self.text = text^

    @staticmethod
    def new(var text: String) -> Self:
        return Self(text^)

    @staticmethod
    def new_inline(var text: String) -> Self:
        if text.byte_length() > INLINE_CAP:
            abort("SmolStr::new_inline exceeds 23-byte inline capacity")
        return Self(text^)

    @staticmethod
    def new_static(text: StaticString) -> Self:
        return Self(String(text))

    def as_str(self) -> String:
        return self.text

    def len(self) -> Int:
        return self.text.byte_length()

    def is_empty(self) -> Bool:
        return self.len() == 0

    def __eq__(self, other: Self) -> Bool:
        return self.text == other.text

    def __eq__(self, other: String) -> Bool:
        return self.text == other

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)

    def __lt__(self, other: Self) -> Bool:
        return self.text < other.text

    def __hash__[H: Hasher](self, mut hasher: H):
        self.text.__hash__(hasher)

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.text)
