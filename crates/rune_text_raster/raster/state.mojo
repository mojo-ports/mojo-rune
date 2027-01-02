# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned per-text-system rasterizer, colour, smoothing, icon, and mask-cache state.

The Windows DirectWrite backend is not available on the supported Mojo target, so the state
keeps the platform-neutral and macOS data only. Step 52.8 adds the outline-run operations.
"""

from std.collections import Dict, List, Optional
from rune_core.color import Color
from rune_image.pixels.mod import Pixels
from rune_text_fonts.collection import FontCollection
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.atlas.mod import Atlas, AtlasBacking, ColorGlyph
from rune_text_raster.atlas.mask_cache.mod import Masks
from rune_text_raster.outline.path import Paths, Emit
from rune_text_raster.raster.apple_hvgl import Faces as HvglFaces
from rune_text_raster.raster.color_glyph.mod import ColorFaces
from rune_text_raster.raster.macos.smoothing import Smoothing
from rune_text_raster.raster.subpixel import SubpixelState
from rune_text_raster.shared.animated_icons import AnimatedIcons
from rune_text_raster.shared.color_icons import ColorIcons
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.shared.glyph_key import GlyphMap
from rune_text_types.tt_raster import ApplePipeline, FontSmoothing, GlyphEffect, SubpixelOrder
from rune_text_types.tt_span import ColorSpan, Span


struct RasterState(Movable):
    """Caller-owned state for rasterization and mask caches."""

    var color_glyphs: GlyphMap[ColorGlyph]
    var color_faces: ColorFaces
    var hvgl_faces: HvglFaces
    var color_pixels: List[Pixels]
    var color_used: List[Bool]
    var color_epoch: UInt64
    var color_bytes: Int
    var color_gauge: CacheLease
    var color_placed: UInt64
    var color_icons: ColorIcons
    var animated_icons: AnimatedIcons
    var ink_spans: List[Tuple[UInt32, UInt32, UInt32]]
    var requested: FontSmoothing
    var respect_user_smoothing: Bool
    var subpixel: SubpixelState
    var apple: Smoothing
    var glide: SIMD[DType.float32, 2]
    var emit: Emit
    var outline_gliding: Bool
    var glyph_effect: Optional[GlyphEffect]
    var paths: Paths
    var face_kinds: Dict[Tuple[UInt64, UInt32], FaceKind]
    var outline_coords: Dict[Tuple[UInt64, UInt32, UInt64], List[Int16]]
    var masks: Masks

    def __init__(out self):
        self.color_glyphs = GlyphMap[ColorGlyph]()
        self.color_faces = ColorFaces()
        self.hvgl_faces = HvglFaces()
        self.color_pixels = List[Pixels]()
        self.color_used = List[Bool]()
        self.color_epoch = 0
        self.color_bytes = 0
        self.color_gauge = CacheLease()
        self.color_placed = 0
        self.color_icons = ColorIcons()
        self.animated_icons = AnimatedIcons()
        self.ink_spans = List[Tuple[UInt32, UInt32, UInt32]]()
        self.requested = FontSmoothing.default()
        self.respect_user_smoothing = True
        self.subpixel = SubpixelState.Auto()
        self.apple = Smoothing()
        self.glide = SIMD[DType.float32, 2](0.0, 0.0)
        self.emit = Emit.Atlas
        self.outline_gliding = True
        self.glyph_effect = None
        self.paths = Paths()
        self.face_kinds = Dict[Tuple[UInt64, UInt32], FaceKind]()
        self.outline_coords = Dict[Tuple[UInt64, UInt32, UInt64], List[Int16]]()
        self.masks = Masks()

    @staticmethod
    def empty() -> RasterState:
        return RasterState()

    def sync_color_gauge(mut self):
        self.color_gauge.set(self.color_bytes)

    def has_masks(self, atlas: Atlas) -> Bool:
        return (
            atlas.has_masks()
            or len(self.color_glyphs) > 0
            or len(self.color_pixels) > 0
            or self.color_icons.has_images()
            or self.animated_icons.has_any
            or len(self.outline_coords) > 0
        )

    def release_masks_inner(
        mut self,
        mut atlas: Atlas,
        mut fonts: FontCollection,
        reset_backing: Bool,
    ):
        var backing = atlas.backing()
        atlas.release_masks_keeping_backing()
        if reset_backing:
            atlas.backing_value = AtlasBacking.Cpu
            atlas.outlines.release()
        else:
            atlas.outlines.release_keeping_backing()
            atlas.backing_value = backing
        self.color_glyphs = GlyphMap[ColorGlyph]()
        self.color_faces = ColorFaces()
        self.hvgl_faces = HvglFaces()
        self.color_pixels = List[Pixels]()
        self.color_used = List[Bool]()
        self.color_epoch += 1
        self.color_bytes = 0
        self.sync_color_gauge()
        self.color_icons.release_images()
        self.animated_icons = AnimatedIcons()
        self.outline_coords = Dict[Tuple[UInt64, UInt32, UInt64], List[Int16]]()
        fonts.clear_retired_blobs()

    def color_glyph_opt(self, color: UInt32) -> Optional[Pixels]:
        var index = Int(color) - 1
        if index < 0 or index >= len(self.color_pixels):
            return None
        return Optional(self.color_pixels[index].copy())

    def touch_color_glyph(mut self, color: UInt32):
        var index = Int(color) - 1
        if index >= 0 and index < len(self.color_used):
            self.color_used[index] = True

    def set_glyph_inks(mut self, element: Color, spans: List[Span]):
        self.apple.set_inks(element, spans)
        self.ink_spans.clear()
        var last_end: UInt32 = 0
        for i in range(len(spans)):
            var span = spans[i]
            if span.start < span.end:
                var ink = UInt32(i + 1)
                if span.start < last_end:
                    pass
                last_end = max(last_end, span.end)
                self.ink_spans.append((span.start, span.end, ink))

    def set_glyph_color_inks(mut self, element: Color, spans: List[ColorSpan]):
        self.apple.set_color_inks(element, spans)
        self.ink_spans.clear()
        for i in range(len(spans)):
            var span = spans[i]
            if span.start < span.end:
                self.ink_spans.append((span.start, span.end, UInt32(i + 1)))

    def font_smoothing(self) -> FontSmoothing:
        return self.requested

    def outline_gliding_value(self) -> Bool:
        return self.outline_gliding

    def set_outline_gliding(mut self, enabled: Bool) -> Bool:
        if self.outline_gliding == enabled:
            return False
        self.outline_gliding = enabled
        return True

    def is_landing_text(self, node: UInt64) -> Bool:
        return self.paths.is_landing(node)

    def subpixel_order(self) -> SubpixelOrder:
        return self.subpixel.current(self.respect_user_smoothing)

    def set_subpixel_order(mut self, order: SubpixelOrder) -> Bool:
        var before = self.subpixel_order()
        self.subpixel = SubpixelState.Explicit(order)
        return before != self.subpixel_order()

    def set_detected_subpixel_order(mut self, order: SubpixelOrder) -> Bool:
        match self.subpixel:
            case SubpixelState.Explicit(_):
                return False
            case _:
                var before = self.subpixel_order()
                self.subpixel = SubpixelState.Detected(order)
                return before != self.subpixel_order()

    def respect_user_font_smoothing(self) -> Bool:
        return self.respect_user_smoothing

    def set_apple_pipeline(mut self, pipeline: ApplePipeline):
        self.apple.set_pipeline(pipeline)

    def apple_pipeline(self) -> ApplePipeline:
        return self.apple.pipeline()

    def set_glyph_effect(mut self, effect: Optional[GlyphEffect]):
        self.glyph_effect = effect

