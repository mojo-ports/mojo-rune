# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/elements/text_hit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Subtree text hit-testing result (`TextHit`). The Runtime::text_at_in and text_offset_on_edge_line
entry points are not ported yet (they need the runtime tree)."""


struct TextHit(Copyable, Equatable):
    """A text element or text field matched by a text hit query, with its presented geometry and
    resolved UTF-8 byte offset. Rust `Option<String>` key is `Optional[String]`, and Rust
    `[f32; 4]` / `[f32; 2]` are `SIMD` vectors. Fields are private; read them through the accessors."""

    var _path: String
    var _key: Optional[String]
    var _rect: SIMD[DType.float32, 4]
    var _local: SIMD[DType.float32, 2]
    var _offset: Int

    def __init__(
        out self,
        var path: String,
        var key: Optional[String],
        rect: SIMD[DType.float32, 4],
        local: SIMD[DType.float32, 2],
        offset: Int,
    ):
        self._path = path^
        self._key = key^
        self._rect = rect
        self._local = local
        self._offset = offset

    def path(self) -> String:
        """Its path in the element tree."""
        return self._path.copy()

    def key(self) -> Optional[String]:
        """Its key, if it has one."""
        return self._key.copy()

    def rect(self) -> SIMD[DType.float32, 4]:
        """Its drawn rect [x, y, w, h] in window points as of the last frame."""
        return self._rect

    def local(self) -> SIMD[DType.float32, 2]:
        """The queried point in this element's own layout points."""
        return self._local

    def offset(self) -> Int:
        """The resolved UTF-8 byte offset inside the element's text."""
        return self._offset

    def __eq__(self, other: Self) -> Bool:
        if self._path != other._path:
            return False
        if self._key.__bool__() != other._key.__bool__():
            return False
        if self._key.__bool__() and self._key.value() != other._key.value():
            return False
        for i in range(4):
            if self._rect[i] != other._rect[i]:
                return False
        for i in range(2):
            if self._local[i] != other._local[i]:
                return False
        return self._offset == other._offset

    def __ne__(self, other: Self) -> Bool:
        return not self.__eq__(other)
