# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-page storage and shelf state shared by atlas, mask-cache and fill code."""

from rune_text_raster.shared.shelf import Shelf
from rune_text_raster.shared.sparse import SparsePage


struct AtlasPage(Movable):
    var data: List[UInt8]
    var dirty: Optional[Tuple[UInt32, UInt32]]
    var dirty_rect: Optional[Tuple[UInt32, UInt32, UInt32, UInt32]]
    var shelf: Shelf
    var sparse: SparsePage
    var epoch: UInt64
    var content_rev: UInt64
    var drained_rev: UInt64

    def __init__(out self, age: UInt64, epoch: UInt64):
        self.data = List[UInt8]()
        self.dirty = None
        self.dirty_rect = None
        self.shelf = Shelf(age)
        self.sparse = SparsePage()
        self.epoch = epoch
        self.content_rev = 0
        self.drained_rev = 0
