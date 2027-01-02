# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-node raster path state for atlas, moving-outline, and landing frames."""

from std.collections import Dict
from rune_core.machine import Effects


enum RasterPath(Copyable, ImplicitlyCopyable, Equatable):
    case Still
    case Moving
    case Landing

    def step(mut self, frame: Frame) -> Effects[PathEffect]:
        if frame == Frame.Moving:
            self = RasterPath.Moving
            return Effects[PathEffect].none()
        if self == RasterPath.Moving:
            self = RasterPath.Landing
            return Effects[PathEffect].one(PathEffect.PlaceMasks)
        self = RasterPath.Still
        return Effects[PathEffect].none()

    def emit(self) -> Emit:
        if self == RasterPath.Still:
            return Emit.Atlas
        return Emit.Outline


enum Frame(Copyable, ImplicitlyCopyable, Equatable):
    case Resting
    case Moving


enum PathEffect(Copyable, ImplicitlyCopyable, Equatable):
    case PlaceMasks


enum Emit(Copyable, ImplicitlyCopyable, Equatable):
    case Atlas
    case Outline


struct Paths(Movable):
    """Tracks non-still text paths across two frames."""

    var now: Dict[UInt64, RasterPath]
    var last: Dict[UInt64, RasterPath]

    def __init__(out self):
        self.now = Dict[UInt64, RasterPath]()
        self.last = Dict[UInt64, RasterPath]()

    def is_empty(self) -> Bool:
        return len(self.now) == 0

    def is_landing(self, node: UInt64) -> Bool:
        var path = self.now.get(node)
        return Bool(path) and path.value() == RasterPath.Landing

    def begin_frame(mut self):
        var old_now = self.now
        self.now = self.last
        self.last = old_now
        self.now.clear()

    def keep_moving(mut self, node: UInt64):
        _ = self.last.pop(node)
        self.now[node] = RasterPath.Moving

    def step(mut self, node: UInt64, frame: Frame) -> Tuple[RasterPath, Effects[PathEffect]]:
        if frame == Frame.Resting and len(self.now) == 0 and len(self.last) == 0:
            return (RasterPath.Still, Effects[PathEffect].none())
        var current = self.now.get(node)
        if current:
            return (current.value(), Effects[PathEffect]())
        var previous = self.last.pop(node)
        var path = previous.value() if previous else RasterPath.Still
        var effects = path.step(frame)
        if path != RasterPath.Still:
            self.now[node] = path
        return (path, effects)

