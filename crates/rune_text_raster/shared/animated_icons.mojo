# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned animation plan, slot and per-frame scratch state.

`plans` and `slots` use the move-aware table adapters from `shared/anim_slots.mojo` because the
plans and coverage buffers are not Copyable in Mojo 1.3.
"""

from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.shared.anim_eval import LayerPool
from rune_text_raster.shared.anim_overrides import NodeOverrides
from rune_text_raster.shared.anim_render_types import RenderScope
from rune_text_raster.shared.anim_slots import PlanTable, SlotTable


struct AnimatedIcons(Movable):
    var plans: PlanTable
    var plan_bytes: Int
    var slots: SlotTable
    var cov_bytes: Int
    var use_clock: UInt64
    var scratch_cov: List[UInt8]
    var scratch_probe_cov: List[UInt8]
    var scratch_buf: List[UInt8]
    var scratch_layers: LayerPool
    var scratch_overrides: List[NodeOverrides]
    var scratch_scopes: List[RenderScope]
    var has_any: Bool
    var gauge: CacheLease

    def __init__(out self):
        self.plans = PlanTable()
        self.plan_bytes = 0
        self.slots = SlotTable()
        self.cov_bytes = 0
        self.use_clock = 0
        self.scratch_cov = List[UInt8]()
        self.scratch_probe_cov = List[UInt8]()
        self.scratch_buf = List[UInt8]()
        self.scratch_layers = LayerPool()
        self.scratch_overrides = List[NodeOverrides]()
        self.scratch_scopes = List[RenderScope]()
        self.has_any = False
        self.gauge = CacheLease()
