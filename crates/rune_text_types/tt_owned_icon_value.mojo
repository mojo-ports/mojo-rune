# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Caller-identified owned icon data with the pure content and cache projections."""
from std.memory import Pointer
from rune_text_types.tt_icon_data import IconCacheKey, IconData
from rune_text_types.tt_icon_view_box import ViewBox, resolve
from rune_text_types.tt_owned_icon_content import OwnedIconContent, canonical_icon_view_bits
from rune_text_types.tt_owned_icon_hash import owned_icon_content_hash


struct OwnedIconValue(Movable):
    """Owned SVG data; `id` is supplied by a cache or host that owns generation allocation."""
    var _id: UInt64
    var _name: String
    var _view: Float32
    var _body: String
    var _content_hash: UInt64

    def __init__(out self, id: UInt64, var name: String, view: Float32, var body: String):
        self._id = id
        self._view = view
        self._content_hash = owned_icon_content_hash(name.copy(), view, body.copy())
        self._name = name^
        self._body = body^

    @staticmethod
    def from_parts(id: UInt64, var name: String, view: Float32, var body: String) -> Self:
        return Self(id, name^, view, body^)

    @staticmethod
    def svg(id: UInt64, var name: String, var body: String) -> Self:
        return Self(id, name^, 0.0, body^)

    def id(self) -> UInt64:
        return self._id

    def name(ref self) -> StringSpan[origin_of(self)]:
        var bytes = self._name.as_bytes()
        var data = Pointer[UInt8, origin_of(self)](unsafe_from_address=Int(bytes.unsafe_ptr()))
        return StringSpan(unsafe_from_utf8=Span(unsafe_ptr=data, length=len(bytes)))

    def view(self) -> Float32:
        return self._view

    def body(ref self) -> StringSpan[origin_of(self)]:
        var bytes = self._body.as_bytes()
        var data = Pointer[UInt8, origin_of(self)](unsafe_from_address=Int(bytes.unsafe_ptr()))
        return StringSpan(unsafe_from_utf8=Span(unsafe_ptr=data, length=len(bytes)))

    def content_hash(self) -> UInt64:
        return self._content_hash

    def approx_bytes(self) -> UInt:
        var result = UInt(56)
        var name_len = UInt(self._name.byte_length())
        var body_len = UInt(self._body.byte_length())
        if name_len > UInt.max - result:
            return UInt.max
        result += name_len
        if body_len > UInt.max - result:
            return UInt.max
        return result + body_len

    def cache_key(self) -> IconCacheKey:
        return IconCacheKey.Dynamic(self._id)

    def same_identity(self, other: Self) -> Bool:
        return self._id == other._id

    def same_content(self, other: Self) -> Bool:
        return (
            self._name == other._name
            and self._body == other._body
            and canonical_icon_view_bits(self._view) == canonical_icon_view_bits(other._view)
        )

    def view_box(ref self) -> Optional[ViewBox]:
        return resolve(self.body(), self._view)

    def data(ref self) -> IconData[origin_of(self), origin_of(self)]:
        return IconData[origin_of(self), origin_of(self)](
            self.name(), self._view, self.body(),
        )

    def content(self) -> OwnedIconContent:
        return OwnedIconContent(self._name.copy(), self._view, self._body.copy())
