# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/be.rs (slice helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`View` is the Mojo stand-in for a borrowed `&[u8]`: an absolute `[base, end)` window into a table."""


@fieldwise_init
struct View(Copyable, ImplicitlyCopyable):
    var base: Int
    var end: Int

    @staticmethod
    def whole(data: List[UInt8]) -> View:
        return View(0, len(data))

    def len(self) -> Int:
        return self.end - self.base

    def u8(self, d: List[UInt8], rel: Int) -> Optional[UInt8]:
        if rel < 0 or rel + 1 > self.end - self.base:
            return None
        return Optional[UInt8](d[self.base + rel])

    def u16(self, d: List[UInt8], rel: Int) -> Optional[UInt16]:
        if rel < 0 or rel + 2 > self.end - self.base:
            return None
        var p = self.base + rel
        return Optional[UInt16]((UInt16(d[p]) << 8) | UInt16(d[p + 1]))

    def i16(self, d: List[UInt8], rel: Int) -> Optional[Int16]:
        var v = self.u16(d, rel)
        if not v:
            return None
        return Optional[Int16](Int16(Int(v.value()) - (0x10000 if v.value() >= 0x8000 else 0)))

    def u24(self, d: List[UInt8], rel: Int) -> Optional[UInt32]:
        if rel < 0 or rel + 3 > self.end - self.base:
            return None
        var p = self.base + rel
        return Optional[UInt32]((UInt32(d[p]) << 16) | (UInt32(d[p + 1]) << 8) | UInt32(d[p + 2]))

    def u32(self, d: List[UInt8], rel: Int) -> Optional[UInt32]:
        if rel < 0 or rel + 4 > self.end - self.base:
            return None
        var p = self.base + rel
        return Optional[UInt32](
            (UInt32(d[p]) << 24) | (UInt32(d[p + 1]) << 16) | (UInt32(d[p + 2]) << 8) | UInt32(d[p + 3])
        )

    def tail(self, off: Int) -> Optional[View]:
        """`tail_at`: window from `off` to the end of this window."""
        if off < 0 or off > self.end - self.base:
            return None
        return Optional[View](View(self.base + off, self.end))

    def slice(self, off: Int, count: Int) -> Optional[View]:
        """`slice_at`."""
        if off < 0 or count < 0 or off > self.end - self.base or count > self.end - self.base - off:
            return None
        return Optional[View](View(self.base + off, self.base + off + count))
