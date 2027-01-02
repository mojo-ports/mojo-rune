# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph/faces.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small LRU cache of platform color glyph faces, including failed opens."""

from rune_port_rt.`fn` import Fn0

comptime MAX_FACES: Int = 4


struct Faces[T: Copyable & Deinitable](Movable):
    var keys: List[Tuple[UInt64, UInt32]]
    var values: List[Optional[Self.T]]

    def __init__(out self):
        self.keys = List[Tuple[UInt64, UInt32]]()
        self.values = List[Optional[Self.T]]()

    def get[
        E: Copyable & Deinitable
    ](
        mut self,
        key: Tuple[UInt64, UInt32],
        open: Fn0[Optional[Self.T], E],
    ) -> Optional[Self.T]:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                var value = self.values[i].copy()
                var result: Optional[Self.T] = None
                if value:
                    result = Optional[Self.T](value.value().copy())
                for j in range(i, len(self.keys) - 1):
                    self.keys[j] = self.keys[j + 1]
                    self.values[j] = self.values[j + 1].copy()
                self.keys[len(self.keys) - 1] = key
                self.values[len(self.values) - 1] = value^
                return result^
        if len(self.keys) == MAX_FACES:
            for i in range(1, len(self.keys)):
                self.keys[i - 1] = self.keys[i]
                self.values[i - 1] = self.values[i].copy()
            _ = self.keys.pop()
            _ = self.values.pop()
        var opened = open()
        self.keys.append(key)
        if opened:
            self.values.append(Optional[Self.T](opened.value().copy()))
            return opened^
        self.values.append(None)
        return None

    def clear(mut self):
        self.keys.clear()
        self.values.clear()

    def len(self) -> Int:
        return len(self.keys)

    def heap_bytes(self) -> Int:
        # Mojo Lists do not expose capacity; report retained logical entry storage.
        return len(self.keys) * 24
