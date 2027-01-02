# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned per-text-system rasterizer, colour, smoothing, icon, and mask-cache state.

The Windows DirectWrite backend is not available on the supported Mojo target, so the state
keeps the platform-neutral and macOS data only. Outline-run operations keep their hint state here.
"""

from std.collections import Dict, List, Optional
from std.math import floor
from std.sys import CompilationTarget
from rune_core.color import Color
from rune_core.machine import Effects
from rune_font.sfnt import FontRef
from rune_image.pixels.mod import Pixels
from rune_text_fonts.collection import FontCollection
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.atlas.mod import Atlas, AtlasBacking, ColorGlyph
from rune_text_raster.atlas.place import Face
from rune_text_raster.atlas.mask_cache.mod import Masks
from rune_text_raster.atlas.mask_cache.codec import font_identity
from rune_text_raster.outline.mod import Hinting
from rune_text_raster.outline.path import Paths, Emit, Frame, PathEffect
from rune_text_raster.raster.apple_hvgl import Faces as HvglFaces
from rune_text_raster.raster.color_glyph.mod import ColorFaces
from rune_text_raster.raster.macos.smoothing import Smoothing
from rune_text_raster.raster.subpixel import SubpixelState
from rune_text_raster.raster.synthetic_bold import stroke as synthetic_bold_stroke
from rune_text_raster.raster.windfoil.mod import (
    CJK_WEIGHT,
    GaspCache,
    ResolvedOutlineRun,
    RunLook,
    face_kind,
    is_tt_hinted,
    outline_hinting_with,
)
from rune_text_raster.shared.animated_icons import AnimatedIcons
from rune_text_raster.shared.color_icons import ColorIcons
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.shared.glyph_key import GlyphMap
from rune_text_types.tt_raster import ApplePipeline, FontSmoothing, GlyphEffect, OutlineHint, SubpixelOrder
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
    var gasp_cache: GaspCache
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
        self.gasp_cache = GaspCache()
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

    def draws_outlines(self, atlas: Atlas, smoothing: FontSmoothing) -> Bool:
        return Bool(smoothing.look()) and atlas.outlines.support.draws_outlines()

    def keep_outline_moving(mut self, atlas: Atlas, smoothing: FontSmoothing, node: UInt64):
        if self.draws_outlines(atlas, smoothing):
            self.paths.keep_moving(node)

    def quarter_pens(self, smoothing: FontSmoothing) -> Bool:
        return Bool(smoothing.look())

    def whole_pens(self, smoothing: FontSmoothing, tt_hinted: Bool) -> Bool:
        if tt_hinted:
            return True
        var look = smoothing.look()
        return Bool(look) and look.value().whole_pens

    def begin_text(
        mut self, atlas: Atlas, smoothing: FontSmoothing, node: UInt64, moving: Bool
    ) -> Effects[PathEffect]:
        var frame = Frame.Moving if moving and self.draws_outlines(atlas, smoothing) else Frame.Resting
        var result = self.paths.step(node, frame)
        self.emit = result[0].emit() if self.draws_outlines(atlas, smoothing) else Emit.Atlas
        return result[1]

    def set_emit(mut self, emit: Emit):
        self.emit = emit

    def emit_value(self) -> Emit:
        return self.emit

    def moving_emit(self, atlas: Atlas, smoothing: FontSmoothing) -> Emit:
        return Emit.Outline if self.draws_outlines(atlas, smoothing) else Emit.Atlas

    def _note_mask_font(mut self, face: Face):
        var id = face.font.data.id()
        if id not in self.masks.font_hashes:
            self.masks.font_hashes[id] = font_identity(face.font.data.data.copy())

    def prepare_outline_run(
        mut self,
        smoothing: FontSmoothing,
        face: Face,
        coords: List[Int16],
        k: Float32,
        ink: UInt32,
    ) -> Optional[ResolvedOutlineRun]:
        """Resolve per-run outline policy and ink state once for the outline drawing path."""
        var blob_id = face.font.data.id()
        var index = face.font.index
        var face_key = (blob_id, index)
        var ppem = face.size * k
        var kind = self.face_kinds.get(face_key)
        var font_ref = Optional[FontRef]()
        var face_kind_value: FaceKind
        if kind:
            face_kind_value = kind.value()
        else:
            try:
                var parsed = FontRef(face.font.data.data.copy(), index)
                face_kind_value = face_kind(parsed.copy())
                self.face_kinds[face_key] = face_kind_value
                font_ref = Optional[FontRef](parsed^)
            except:
                return None
        if face_kind_value == FaceKind.Color or face_kind_value == FaceKind.Platform:
            return None
        var gasp = Optional[Bool]()
        var smoothing_look = smoothing.look()
        if (
            not CompilationTarget.is_macos()
            and face_kind_value == FaceKind.Hinted
            and smoothing_look
            and smoothing_look.value().hint == OutlineHint.DirectWrite
        ):
            var cached = self.gasp_cache.lookup(blob_id, index, ppem)
            if cached:
                gasp = cached
            else:
                if not font_ref:
                    try:
                        font_ref = Optional[FontRef](FontRef(face.font.data.data.copy(), index))
                    except:
                        return None
                var fitted = self.gasp_cache.grid_fits(
                    blob_id, index, ppem, font_ref.value().copy()
                )
                if not fitted:
                    return None
                gasp = fitted
        var maybe_hinting = outline_hinting_with(
            smoothing, face_kind_value, ppem, gasp
        )
        if not maybe_hinting:
            return None
        var hinting = maybe_hinting.value()
        self._note_mask_font(face)
        if len(coords) > 0 and (blob_id, index, face.coords_key) not in self.outline_coords:
            self.outline_coords[(blob_id, index, face.coords_key)] = coords.copy()
        var tt_hinted = is_tt_hinted(hinting)
        var quarters = self.quarter_pens(smoothing)
        var whole = self.whole_pens(smoothing, tt_hinted)
        var coverage: UInt32 = 0
        if smoothing_look:
            coverage = UInt32(smoothing_look.value().coverage.to_tag())
            if coverage == UInt32(2) and self.subpixel_order().is_bgr():
                coverage = UInt32(4)
        var weight = Float64(1.0)
        if smoothing == FontSmoothing.Windfoil:
            weight = CJK_WEIGHT if tt_hinted else Float64(0.93)
        var radius = self.apple.radius(ink, ppem) * weight
        if face.bold:
            radius += Float64(synthetic_bold_stroke(ppem)) / 2.0
        var run_look = RunLook.Ready(ink, Float32(radius), 0)
        if (
            face.skew == 0
            and not tt_hinted
            and (not smoothing_look or smoothing_look.value().hint == OutlineHint.CoreGraphics)
            and ppem >= 7.0 and ppem <= 18.0 and floor(ppem) == ppem
            and self.apple.resolve().hint
        ):
            if not font_ref:
                try:
                    font_ref = Optional[FontRef](FontRef(face.font.data.data.copy(), index))
                except:
                    return None
            var transform = self.apple.hint(
                font_ref.value().copy(),
                (blob_id, index, face.coords_key),
                coords.copy(),
                Float64(ppem),
                radius,
            )
            if transform:
                var values = SIMD[DType.float64, 16](0)
                for i in range(min(11, len(transform.value().values))):
                    values[i] = transform.value().values[i]
                run_look = RunLook.PendingCg(ink, Float32(radius), values)
        return Optional[ResolvedOutlineRun](ResolvedOutlineRun(
            smoothing,
            blob_id,
            index,
            face.coords_key,
            face.skew,
            ppem,
            hinting,
            hinting.key(),
            tt_hinted,
            quarters,
            whole,
            coverage,
            run_look,
        ))

