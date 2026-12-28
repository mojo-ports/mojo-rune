# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/bridge/val.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Copyable, lifetime-free JS values (Val) and heap slot tags (SlotKind) scoped to a host call frame."""
from std.collections import Optional


comptime UI_TOKEN_BIT: UInt64 = UInt64(1) << 47
comptime MAX_TOKEN: UInt64 = UI_TOKEN_BIT - 1
comptime MAX_UI_HANDLE: UInt64 = UI_TOKEN_BIT - 1
comptime MAX_SAFE_INT: Float64 = 9007199254740991.0


enum SlotKind(Copyable, ImplicitlyCopyable):
    """Classification of a heap-backed Val.Slot captured at intern time (O(1) tag check)."""

    case Str
    case Object
    case Array
    case Function
    case Bytes
    case Other


@fieldwise_init
struct TokenBits(Copyable, ImplicitlyCopyable, Equatable):
    """Normalized 48-bit inline token payload. Private field: built only through Val constructors."""

    var raw: UInt64


union Val(Copyable):
    """A live JS value valid within the active host call frame.

    Heap-backed values carry (frame_gen, slot_index, SlotKind) so stale values cannot alias another
    call frame's slots.
    """

    case Undefined(Int)
    case Null(Int)
    case Bool(Bool)
    case Num(Float64)
    case Token(TokenBits)
    case Slot(UInt32, UInt32, SlotKind)

    def is_undefined(self) -> Bool:
        match self:
            case Self.Undefined(_):
                return True
            case _:
                return False

    def is_null(self) -> Bool:
        match self:
            case Self.Null(_):
                return True
            case _:
                return False

    def is_nullish(self) -> Bool:
        return self.is_undefined() or self.is_null()

    def is_str(self) -> Bool:
        match self:
            case Self.Slot(_, _, kind):
                return kind == SlotKind.Str
            case _:
                return False

    def is_obj_ref(self) -> Bool:
        match self:
            case Self.Slot(_, _, kind):
                return (
                    kind == SlotKind.Object
                    or kind == SlotKind.Array
                    or kind == SlotKind.Function
                    or kind == SlotKind.Bytes
                )
            case _:
                return False

    def as_bool(self) -> Optional[Bool]:
        match self:
            case Self.Bool(b):
                return Optional[Bool](b)
            case _:
                return None

    def as_f64(self) -> Optional[Float64]:
        match self:
            case Self.Num(n):
                return Optional[Float64](n)
            case _:
                return None

    def as_token(self) -> Optional[UInt64]:
        """The 47-bit payload if this is a public host token, else None (internal UI handles excluded)."""
        match self:
            case Self.Token(bits):
                if (bits.raw & UI_TOKEN_BIT) == 0:
                    return Optional[UInt64](bits.raw)
                return None
            case _:
                return None

    def as_ui_handle(self) -> Optional[UInt64]:
        match self:
            case Self.Token(bits):
                if (bits.raw & UI_TOKEN_BIT) != 0:
                    return Optional[UInt64](bits.raw & MAX_UI_HANDLE)
                return None
            case _:
                return None

    def as_i64(self) -> Optional[Int64]:
        var n = self.as_f64()
        if not n:
            return None
        var v = n.value()
        var safe = v >= -MAX_SAFE_INT and v <= MAX_SAFE_INT
        if v == v and v - Float64(Int64(v)) == 0.0 and safe:
            return Optional[Int64](Int64(v))
        return None

    def as_u32(self) -> Optional[UInt32]:
        var n = self.as_f64()
        if not n:
            return None
        var v = n.value()
        if v == v and v - Float64(UInt32(v)) == 0.0 and v >= 0.0 and v <= 4294967295.0:
            return Optional[UInt32](UInt32(v))
        return None

    def as_i32(self) -> Optional[Int32]:
        var n = self.as_f64()
        if not n:
            return None
        var v = n.value()
        var in_range = v >= -2147483648.0 and v <= 2147483647.0
        if v == v and v - Float64(Int32(v)) == 0.0 and in_range:
            return Optional[Int32](Int32(v))
        return None


def val_bool(b: Bool) -> Val:
    return Val.Bool(b)


def val_num(n: Float64) -> Val:
    return Val.Num(n)


def val_token(payload: UInt64) -> Val:
    """Opaque 47-bit host token; bit 47 is cleared so tokens never collide with UI handles."""
    return Val.Token(TokenBits(payload & MAX_TOKEN))


def val_try_token(payload: UInt64) -> Optional[Val]:
    if payload <= MAX_TOKEN:
        return Optional[Val](Val.Token(TokenBits(payload)))
    return None


def val_ui_handle(raw_47: UInt64) -> Val:
    """Internal @rune/ui element handle token with bit 47 set."""
    return Val.Token(TokenBits(UI_TOKEN_BIT | (raw_47 & MAX_UI_HANDLE)))
