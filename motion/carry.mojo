# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/carry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What a frame reports, kept readable until the next one."""


struct Carry[T: Copyable & Deinitable](Copyable):
    """Items a frame reports: `begin` drops what the previous frame reported, `end` marks this one."""
    var items: List[Self.T]
    var reported: Int

    def __init__(out self):
        self.items = List[Self.T]()
        self.reported = 0

    def begin(mut self):
        var keep = List[Self.T]()
        for i in range(self.reported, len(self.items)):
            keep.append(self.items[i].copy())
        self.items = keep^
        self.reported = 0

    def end(mut self):
        self.reported = len(self.items)

    def push(mut self, var item: Self.T):
        self.items.append(item^)

    def len(self) -> Int:
        return len(self.items)
