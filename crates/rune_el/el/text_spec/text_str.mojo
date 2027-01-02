# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/text_spec/text_str.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""String storage for `TextSpec::content` (`TextStr`): Static, Shared, Owned or Inline, by kind.

Deviations: Mojo has no borrowed `&'static str` or `Rc<str>`, so every kind keeps its bytes in a `String` and
`Shared` also holds an `ArcPointer[String]` (strong count from `ArcPointer.count()`). The 24-byte size lock, the
zero-padded inline buffer (`InlineTextStr.buf`), `from_args` (no `format_args!` in Mojo; use `from_parts`) and the
exact-fit pool (`alloc_exact_boxed_str`, not ported) do not apply. `Static` identity (`ptr::eq`) is not observable.
`wipe` zeroes the `String` bytes through `rune_core.wipe`'s `wipe_bytes`, which on a `String` is done by
overwriting via an unsafe pointer memset."""
from std.memory import ArcPointer

comptime INLINE_CAP = 22


enum TextStrKind(Copyable, ImplicitlyCopyable, Equatable):
    case Static
    case Shared
    case Owned
    case Inline


struct TextStr(Copyable, Equatable, Defaultable):
    var kind: TextStrKind
    var s: String
    var shared: Optional[ArcPointer[String]]

    def __init__(out self):
        self.kind = TextStrKind.Static
        self.s = String("")
        self.shared = None

    @staticmethod
    def EMPTY() -> TextStr:
        return TextStr()

    @staticmethod
    def from_static(s: String) -> TextStr:
        var t = TextStr()
        t.s = s
        return t^

    @staticmethod
    def from_shared(s: ArcPointer[String]) -> TextStr:
        """O(1) clones; `EMPTY` when empty."""
        if s[].byte_length() == 0:
            return TextStr()
        var t = TextStr()
        t.kind = TextStrKind.Shared
        t.s = s[]
        t.shared = Optional[ArcPointer[String]](s)
        return t^

    @staticmethod
    def owned_from_str(s: String) -> TextStr:
        if s.byte_length() == 0:
            return TextStr()
        var t = TextStr()
        t.kind = TextStrKind.Owned
        t.s = s
        return t^

    @staticmethod
    def from_str(s: String) -> TextStr:
        """`From<&str>`: empty is EMPTY, up to `INLINE_CAP` bytes inline, else owned."""
        var n = s.byte_length()
        if n == 0:
            return TextStr()
        var t = TextStr()
        t.s = s
        t.kind = TextStrKind.Inline if n <= INLINE_CAP else TextStrKind.Owned
        return t^

    @staticmethod
    def from_char(c: String) -> TextStr:
        """`From<char>`: always inline (`c` is one code point)."""
        var t = TextStr()
        t.kind = TextStrKind.Inline
        t.s = c
        return t^

    @staticmethod
    def from_parts(parts: List[String]) -> TextStr:
        """What `from_args` yields for the concatenated output of `parts`."""
        var joined = String("")
        for p in parts:
            joined += p
        return TextStr.from_str(joined)

    def as_str(self) -> String:
        return self.s

    def as_bytes(self) -> Span[Byte, origin_of(self.s)]:
        return self.s.as_bytes()

    def len(self) -> Int:
        return self.s.byte_length()

    def is_empty(self) -> Bool:
        return self.s.byte_length() == 0

    def capacity(self) -> Int:
        """Heap bytes uniquely owned (0 for Static, Inline and a shared handle with count > 1)."""
        if self.kind == TextStrKind.Owned:
            return self.len()
        if self.kind == TextStrKind.Shared:
            if self.shared.value().count() == 1:
                return self.len()
        return 0

    def shrink_to_fit(mut self):
        pass

    def heap_bytes(self) -> Int:
        if self.kind == TextStrKind.Owned:
            return self.len()
        if self.kind == TextStrKind.Shared:
            return self.len() // Int(self.shared.value().count())
        return 0

    def into_string(var self) -> String:
        return self.s

    def materialize_owned(mut self):
        """Moves non-empty content into a uniquely owned buffer; an inline buffer is wiped first."""
        if self.kind == TextStrKind.Owned:
            return
        if self.kind == TextStrKind.Inline:
            var copy = self.s
            self._zero()
            self.s = copy
        if self.s.byte_length() == 0:
            self.kind = TextStrKind.Static
        else:
            self.kind = TextStrKind.Owned
        self.shared = None

    def _zero(mut self):
        var n = self.s.byte_length()
        if n > 0:
            var p = self.s.unsafe_ptr_mut()
            for i in range(n):
                p.unsafe_offset(i)[] = 0

    def wipe(mut self):
        """Zeroizes an owned or inline buffer and resets to EMPTY."""
        if self.kind == TextStrKind.Owned or self.kind == TextStrKind.Inline:
            self._zero()
        self.s = String("")
        self.kind = TextStrKind.Static
        self.shared = None

    def is_static(self) -> Bool:
        return self.kind == TextStrKind.Static

    def is_shared(self) -> Bool:
        return self.kind == TextStrKind.Shared

    def is_inline(self) -> Bool:
        return self.kind == TextStrKind.Inline

    def as_shared(self) -> Optional[ArcPointer[String]]:
        return self.shared.copy()

    def __eq__(self, o: TextStr) -> Bool:
        return self.s == o.s

    def __ne__(self, o: TextStr) -> Bool:
        return not (self == o)

    def __lt__(self, o: TextStr) -> Bool:
        return self.s < o.s
