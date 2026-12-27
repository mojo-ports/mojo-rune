# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Normalized four-byte ISO 15924 font fallback keys."""
from std.hash import Hashable, Hasher
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script, _is_alpha, _lower, _upper


struct ScriptTag(Copyable, ImplicitlyCopyable, Equatable, Comparable, Hashable):
    var _bytes: ByteTag

    def __init__(out self, bytes: ByteTag):
        self._bytes = ByteTag(_upper(bytes[0]), _lower(bytes[1]), _lower(bytes[2]), _lower(bytes[3]))

    @staticmethod
    def new(bytes: ByteTag) -> ScriptTag:
        return ScriptTag(bytes)

    @staticmethod
    def parse(tag: StringSpan) -> Optional[ScriptTag]:
        var bytes = tag.as_bytes()
        if len(bytes) != 4:
            return None
        for byte in bytes:
            if not _is_alpha(byte):
                return None
        return ScriptTag(ByteTag(bytes[0], bytes[1], bytes[2], bytes[3]))

    @staticmethod
    def from_script(script: Script) -> ScriptTag:
        return ScriptTag(script.to_bytes())

    def as_bytes(self) -> ByteTag:
        return self._bytes

    def to_script(self) -> Script:
        return Script.from_bytes(self._bytes)

    def __eq__(self, other: Self) -> Bool:
        return self._bytes == other._bytes

    def __lt__(self, other: Self) -> Bool:
        return self.to_script() < other.to_script()

    def __hash__[H: Hasher](self, mut hasher: H):
        for i in range(4):
            self._bytes[i].__hash__(hasher)
