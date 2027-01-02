# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform color glyph fallback for sbix images outside the bitmap decoder."""

from rune_port_rt.`fn` import Fn0
from rune_font.sfnt import FontRef
from rune_image.pixels.mod import Pixels, pixels_from_rgba
from rune_svg.geom import Placement
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_raster.raster.color_glyph.core_text import Face
from rune_text_raster.raster.color_glyph.faces import Faces
from rune_text_raster.raster.color_glyph.sbix import needs_platform_ref


@fieldwise_init
struct FaceOpenEnv(Copyable):
    var blob: FontBlob
    var index: UInt32


def _open_face(env: FaceOpenEnv) -> Optional[Face]:
    return Face.open(env.blob, env.index)


struct ColorFaces(Movable):
    """Least-recently-used cache of Core Text descriptors, capped at four font faces.
    """

    var cache: Faces[Face]

    def __init__(out self):
        self.cache = Faces[Face]()

    def get(mut self, blob: FontBlob, index: UInt32) -> Optional[Face]:
        var open = Fn0[Optional[Face], FaceOpenEnv](
            FaceOpenEnv(blob.copy(), index), _open_face
        )
        return self.cache.get((blob.id(), index), open)

    def clear(mut self):
        self.cache.clear()

    def heap_bytes(self) -> Int:
        return self.cache.heap_bytes()

    def len(self) -> Int:
        return self.cache.len()


def unpremultiply_rgba(mut data: List[UInt8]):
    """Convert premultiplied RGBA8 to straight RGBA8 in place."""
    var pixels = len(data) // 4
    for i in range(pixels):
        var at = i * 4
        var alpha = Int(data[at + 3])
        if alpha != 0 and alpha != 255:
            for c in range(3):
                var channel = Int(data[at + c])
                data[at + c] = UInt8(
                    min((channel * 255 + alpha // 2) // alpha, 255)
                )


def platform_rgba(
    mut faces: ColorFaces,
    blob: FontBlob,
    index: UInt32,
    font_ref: FontRef,
    glyph: UInt32,
    size: Float32,
) -> Optional[Tuple[List[UInt8], Placement]]:
    """Rasterize the platform-only sbix image in the requested face and size."""
    if glyph > 65535:
        return None
    var gid = UInt16(glyph)
    if not needs_platform_ref(font_ref, gid):
        return None
    var face = faces.get(blob, index)
    if not face:
        return None
    return face.value().rasterize_rgba(gid, size)


def platform(
    mut faces: ColorFaces,
    blob: FontBlob,
    index: UInt32,
    font_ref: FontRef,
    glyph: UInt32,
    size: Float32,
) -> Optional[Tuple[Pixels, Placement]]:
    var rgba = platform_rgba(faces, blob, index, font_ref, glyph, size)
    if not rgba:
        return None
    var frame = rgba.take()
    var pixels = pixels_from_rgba(
        Int(frame[1].width), Int(frame[1].height), frame[0].copy()
    )
    return Optional[Tuple[Pixels, Placement]]((pixels^, frame[1]))
