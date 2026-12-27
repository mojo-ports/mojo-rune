# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime twin of the `bitflags!` macro.

Deviations: Mojo has no macros, so a flag set is described by a `FlagTable`
(name, value, enabled; `enabled=False` stands for a `#[cfg(...)]`-disabled flag)
and `Flags` carries its table. Backing integer is always UInt64 (no u128 or
signed backings).
"""


@fieldwise_init
struct NamedFlag(Copyable, ImplicitlyCopyable):
    var name: String
    var bits: UInt64


struct FlagTable(Copyable):
    var names: List[String]
    var values: List[UInt64]
    var enabled: List[Bool]

    def __init__(out self):
        self.names = List[String]()
        self.values = List[UInt64]()
        self.enabled = List[Bool]()

    def add(mut self, name: String, value: UInt64, enabled: Bool = True):
        self.names.append(name)
        self.values.append(value)
        self.enabled.append(enabled)

    def all_bits(self) -> UInt64:
        var bits = UInt64(0)
        for i in range(len(self.values)):
            if self.enabled[i]:
                bits |= self.values[i]
        return bits


struct FlagsIterNames(Copyable):
    var flags: FlagTable
    var idx: Int
    var original: UInt64
    var remaining: UInt64

    def __init__(out self, var flags: FlagTable, original: UInt64, remaining: UInt64):
        self.flags = flags^
        self.idx = 0
        self.original = original
        self.remaining = remaining

    def next(mut self) -> Optional[NamedFlag]:
        var original = self.original
        var remaining = self.remaining
        while self.idx < len(self.flags.values):
            if remaining == 0:
                return None
            var i = self.idx
            self.idx += 1
            if not self.flags.enabled[i]:
                continue
            var bits = self.flags.values[i]
            if bits != 0 and (original & bits) == bits and (remaining & bits) != 0:
                remaining &= ~bits
                self.remaining = remaining
                return NamedFlag(self.flags.names[i], bits)
        return None


struct FlagsIter(Copyable):
    var inner: FlagsIterNames
    var done: Bool

    def __init__(out self, var flags: FlagTable, original: UInt64, remaining: UInt64):
        self.inner = FlagsIterNames(flags^, original, remaining)
        self.done = False

    def next(mut self) -> Optional[UInt64]:
        var named = self.inner.next()
        if named:
            return named.value().bits
        if not self.done:
            self.done = True
            var rem = self.inner.remaining
            if rem != 0:
                return rem
        return None


struct Flags(Copyable, Equatable, Writable):
    var table: FlagTable
    var raw: UInt64

    def __init__(out self, var table: FlagTable, raw: UInt64):
        self.table = table^
        self.raw = raw

    def _with(self, raw: UInt64) -> Self:
        return Self(self.table.copy(), raw)

    def empty(self) -> Self:
        return self._with(0)

    def all(self) -> Self:
        return self._with(self.table.all_bits())

    def bits(self) -> UInt64:
        return self.raw

    def from_bits(self, bits: UInt64) -> Optional[Self]:
        if (bits & self.table.all_bits()) == bits:
            return self._with(bits)
        return None

    def from_bits_truncate(self, bits: UInt64) -> Self:
        return self._with(bits & self.table.all_bits())

    def from_bits_retain(self, bits: UInt64) -> Self:
        return self._with(bits)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        var all = self.table.all_bits()
        return (self.raw & all) == all

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~self.table.all_bits()) != 0

    def contains(self, other: Self) -> Bool:
        return (self.raw & other.raw) == other.raw

    def intersects(self, other: Self) -> Bool:
        return (self.raw & other.raw) != 0

    def insert(mut self, other: Self):
        self.raw |= other.raw

    def remove(mut self, other: Self):
        self.raw &= ~other.raw

    def toggle(mut self, other: Self):
        self.raw ^= other.raw

    def set(mut self, other: Self, value: Bool):
        if value:
            self.insert(other)
        else:
            self.remove(other)

    def clear(mut self):
        self.raw = 0

    def truncate(mut self):
        self.raw &= self.table.all_bits()

    def union(self, other: Self) -> Self:
        return self._with(self.raw | other.raw)

    def intersection(self, other: Self) -> Self:
        return self._with(self.raw & other.raw)

    def difference(self, other: Self) -> Self:
        return self._with(self.raw & ~other.raw)

    def symmetric_difference(self, other: Self) -> Self:
        return self._with(self.raw ^ other.raw)

    def complement(self) -> Self:
        return self._with(~self.raw & self.table.all_bits())

    def from_name(self, name: String) -> Optional[Self]:
        if name.byte_length() == 0:
            return None
        for i in range(len(self.table.names)):
            if self.table.enabled[i] and self.table.names[i] == name:
                return self._with(self.table.values[i])
        return None

    def iter(self) -> FlagsIter:
        return FlagsIter(self.table.copy(), self.raw, self.raw)

    def iter_names(self) -> FlagsIterNames:
        return FlagsIterNames(self.table.copy(), self.raw, self.raw)

    def __or__(self, other: Self) -> Self:
        return self.union(other)

    def __and__(self, other: Self) -> Self:
        return self.intersection(other)

    def __xor__(self, other: Self) -> Self:
        return self.symmetric_difference(other)

    def __sub__(self, other: Self) -> Self:
        return self.difference(other)

    def __invert__(self) -> Self:
        return self.complement()

    def __eq__(self, other: Self) -> Bool:
        return self.raw == other.raw

    def __ne__(self, other: Self) -> Bool:
        return self.raw != other.raw

    def write_to(self, mut writer: Some[Writer]):
        writer.write("Flags(", self.raw, ")")

    def extend(mut self, items: List[UInt64]):
        for i in range(len(items)):
            self.raw |= items[i]
