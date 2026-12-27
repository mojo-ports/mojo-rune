# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/atlas/glyph_emit/ and crates/rune-runtime-paint/src/runtime/paint/content/text/glyphs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Frame-local shelf packing for grayscale Windfoil glyph masks."""
from rune_cpu_boot.glyph_fill import ATLAS_SIZE
from rune_font.glyf import GlyphScratch
from rune_paint.instance import Instance, Kind
from rune_text.ltr_layout import LtrTextLayouter, TextLayout
from rune_text_raster.windfoil.build import extract
from rune_text_raster.windfoil.mask import Mask, windfoil_mask
from rune_text_raster.windfoil.place import place

comptime V4 = SIMD[DType.float32, 4]


def macos_chromium_coverage_exponent(fill: V4) -> Float32:
    # rune-text-raster/src/raster/coretext_match.rs uses the Windows
    # endpoints for Chromium-weight outlines on Apple platforms.
    if fill[3] <= 0:
        return 1
    var luma = min(max(
        (0.2126 * fill[0] + 0.7152 * fill[1] + 0.0722 * fill[2]) / fill[3],
        Float32(0),
    ), Float32(1))
    return Float32(1.12) + (Float32(0.45) - Float32(1.12)) * luma


struct TextAtlas(Movable):
    var pages: List[List[UInt8]]
    var x: Int
    var y: Int
    var row_height: Int

    def __init__(out self):
        self.pages = List[List[UInt8]]()
        self.x = 0
        self.y = 0
        self.row_height = 0

    def _insert(mut self, mask: Mask) raises -> Tuple[Int, Int, Int]:
        if mask.width > ATLAS_SIZE or mask.height > ATLAS_SIZE:
            raise Error("Glyph mask exceeds the atlas page dimensions")
        if self.x + mask.width > ATLAS_SIZE:
            self.x = 0
            self.y += self.row_height
            self.row_height = 0
        if len(self.pages) == 0 or self.y + mask.height > ATLAS_SIZE:
            self.pages.append(List[UInt8](length=ATLAS_SIZE * ATLAS_SIZE, fill=0))
            self.x = 0
            self.y = 0
            self.row_height = 0
        var page = len(self.pages) - 1
        for row in range(mask.height):
            var offset = (row + self.y) * ATLAS_SIZE + self.x
            for column in range(mask.width):
                self.pages[page][offset + column] = mask.pixels[row * mask.width + column]
        var pos = (self.x, self.y, page)
        self.x += mask.width
        self.row_height = max(self.row_height, mask.height)
        return pos

    def emit(
        mut self, mut instances: List[Instance], layouter: LtrTextLayouter, layout: TextLayout,
        x: Float32, y: Float32, ppem: Float32, color: V4, clip: V4,
    ) raises:
        var scratch = GlyphScratch()
        var exponent = macos_chromium_coverage_exponent(color)
        for glyph in layout.glyphs:
            var outline = extract(layouter.font, glyph.id, scratch)
            if not outline:
                continue
            var pen = place(x + glyph.x, y + glyph.y, ppem)
            var mask = windfoil_mask(outline.value(), ppem, pen.subpx, pen.subpy)
            if mask.width <= 0 or mask.height <= 0:
                continue
            var at = self._insert(mask)
            var item = Instance.zeroed()
            item.rect = V4(
                pen.x + Float32(mask.left), pen.y + Float32(mask.top),
                Float32(mask.width), Float32(mask.height),
            )
            item.fill = color
            item.clip = clip
            item.uv = V4(Float32(at[0]), Float32(at[1]), 0, 0)
            item.params = V4(0, Kind.Glyph.as_f32(), Float32(at[2]), exponent)
            instances.append(item)
