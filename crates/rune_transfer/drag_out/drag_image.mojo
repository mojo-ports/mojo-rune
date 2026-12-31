# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/drag_image.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The picture a drag shows under the pointer (`DragImage`).

Deviation: `DragImage::over` (which composites onto a backing colour through `rune-image` and
the `png` feature) is not ported; it needs PNG decoding and colour blending. `Placement::At`
and `align_snapshot_to_bounds` are ported as plain geometry, though the GPU snapshot that
produces them is not.
"""

from std.math import isinf, isnan
from rune_codecs.png_decode import decode_png_rgba8
from rune_core.color import Color
from rune_motion.math import round_away
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_transfer.drag_out.png_enc import encode_png

comptime PL_POINTER: Int = 0  # centred under the press
comptime PL_ELEMENT: Int = 1  # over the element's top-left, at its full (unclipped) size
comptime PL_HOTSPOT: Int = 2  # image-local (hx, hy) sits under the press
comptime PL_AT: Int = 3  # top-left at a window-point origin, at the image's own size

comptime Rect = Tuple[Float32, Float32, Float32, Float32]


def _finite(v: Float32) -> Bool:
    return not (isnan(v) or isinf(v))


struct DragImage(Copyable, Movable):
    var png: List[UInt8]
    var has_size: Bool
    var width: Float32
    var height: Float32
    var placement: Int
    var place_x: Float32
    var place_y: Float32

    def __init__(out self, var png: List[UInt8]):
        self.png = png^
        self.has_size = False
        self.width = 0
        self.height = 0
        self.placement = PL_POINTER
        self.place_x = 0
        self.place_y = 0

    @staticmethod
    def from_png(var bytes: List[UInt8]) -> DragImage:
        return DragImage(bytes^)

    @staticmethod
    def from_rgba(width: Int, height: Int, pixels: List[UInt8]) -> Optional[DragImage]:
        """Straight-alpha sRGB RGBA8 pixels. None if `pixels` isn't `width * height * 4` bytes."""
        from rune_transfer.drag_out.png_enc import encode_png

        var png = encode_png(width, height, pixels)
        if not png:
            return None
        return DragImage(png.value().copy())

    def size(var self, width: Float32, height: Float32) -> DragImage:
        """Draw it this many points wide and high."""
        self.has_size = True
        self.width = width
        self.height = height
        return self^

    def over_element(var self) -> DragImage:
        """Start the drag with the image over the element, filling its bounds (scaled to fit)."""
        self.placement = PL_ELEMENT
        return self^

    def at_origin(var self, x: Float32, y: Float32) -> DragImage:
        """Places the image at an exact window-point origin (used by GPU element snapshots)."""
        self.placement = PL_AT
        self.place_x = x
        self.place_y = y
        return self^

    def hotspot(var self, x: Float32, y: Float32) -> DragImage:
        """Position the image so `(x, y)` in image-local points sits under the pointer.

        Non-finite values are treated as 0.0.
        """
        self.placement = PL_HOTSPOT
        self.place_x = x if _finite(x) else Float32(0)
        self.place_y = y if _finite(y) else Float32(0)
        return self^

    def hotspot_point(self) -> Optional[Tuple[Float32, Float32]]:
        """The image-local hotspot set by `hotspot`, if any."""
        if self.placement == PL_HOTSPOT:
            return Tuple[Float32, Float32](self.place_x, self.place_y)
        return None

    def points(self) -> Optional[Tuple[Float32, Float32]]:
        if self.has_size:
            return Tuple[Float32, Float32](self.width, self.height)
        return None

    def align_snapshot_to_bounds(mut self, rect: Rect, bounds: Rect, press: Tuple[Float32, Float32]):
        """Aligns a snapshot (`PL_AT`) to `bounds` when an in-app drag left `rect`, keeping the
        grab offset under `press`."""
        if self.placement != PL_AT:
            return
        var inside_rect = (
            press[0] >= rect[0] and press[0] <= rect[0] + rect[2]
            and press[1] >= rect[1] and press[1] <= rect[1] + rect[3]
        )
        var moved_x = abs(bounds[0] - rect[0]) > 0.5
        var moved_y = abs(bounds[1] - rect[1]) > 0.5
        if not inside_rect and (moved_x or moved_y):
            self.placement = PL_ELEMENT

    def frame(self, bounds: Rect, press: Tuple[Float32, Float32], natural: Tuple[Float32, Float32]) -> Rect:
        """Where the drag image starts, as (x, y, w, h) in window points.

        `bounds` is the element's unclipped rect, and `natural` the image's size in points when
        `size` wasn't set.
        """
        var w = natural[0]
        var h = natural[1]
        if self.has_size:
            w = self.width
            h = self.height
        if self.placement == PL_POINTER:
            return Rect(press[0] - w / 2, press[1] - h / 2, w, h)
        if self.placement == PL_ELEMENT:
            if self.has_size:
                w = self.width
                h = self.height
            else:
                w = bounds[2]
                h = bounds[3]
            if _finite(w):
                w = max(w, Float32(1))
            if _finite(h):
                h = max(h, Float32(1))
            return Rect(bounds[0], bounds[1], w, h)
        if self.placement == PL_HOTSPOT:
            return Rect(press[0] - self.place_x, press[1] - self.place_y, w, h)
        return Rect(self.place_x, self.place_y, w, h)

    def over(self, backing: Color) -> Optional[DragImage]:
        """Flattens PNG alpha over `backing` in linear light; returns None if decoding fails."""
        try:
            var decoded = decode_png_rgba8(self.png.copy())
            var width = decoded.width
            var height = decoded.height
            var rgba = decoded.rgba.copy()
            for i in range(0, len(rgba), 4):
                var alpha = Float32(rgba[i + 3]) / 255.0
                for channel in range(3):
                    var bg = backing.r if channel == 0 else (backing.g if channel == 1 else backing.b)
                    var c = Float32(rgba[i + channel]) / 255.0
                    var linear = srgb_decode(c) * alpha + bg * (1.0 - alpha)
                    var encoded = round_away(srgb_encode(linear) * 255.0)
                    if encoded < 0.0:
                        encoded = 0.0
                    if encoded > 255.0:
                        encoded = 255.0
                    rgba[i + channel] = UInt8(encoded)
                rgba[i + 3] = 255
            var encoded_png = encode_png(width, height, rgba)
            if not encoded_png:
                return None
            var out = DragImage(encoded_png.value().copy())
            out.has_size = self.has_size
            out.width = self.width
            out.height = self.height
            out.placement = self.placement
            out.place_x = self.place_x
            out.place_y = self.place_y
            return Optional[DragImage](out^)
        except:
            return None
