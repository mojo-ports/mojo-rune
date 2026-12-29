# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil.rs (FaceKind)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FaceKind: what kind of font face a glyph comes from, which decides whether outlines can draw it.

Only the enum is ported here. `face_kind(font)` (the classifier that reads the font tables) and
`outline_hinting_with` need the font parser and the hinting bodies of later parts, so they stay
out of this file.
"""


enum FaceKind(Copyable, ImplicitlyCopyable, Equatable):
    """The five kinds of face. Outlines cannot draw `Color` or `Platform` faces.

    Plain: no special tables, an ordinary outline face.
    Color: it has colour glyphs, which outlines can't draw.
    Platform: it uses a platform-only glyph table (such as `hvgl`), which outlines can't draw.
    Cjk: its `OS/2` ranges claim Han, kana or Hangul.
    Hinted: it carries TrueType hints (a font program, `fpgm`).
    """

    case Plain
    case Color
    case Platform
    case Cjk
    case Hinted
