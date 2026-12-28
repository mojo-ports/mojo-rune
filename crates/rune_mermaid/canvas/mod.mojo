# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vector canvas, text measurement, geometry primitives and scene assembly.

Only the submodules ported so far are listed here. `builder`, `ink`, `scene`, `curves`, `drawing`,
`fences`, `hover`, `parts`, `scenes`, `shape` and `svg` belong to later parts of step 152 and are
added to this file when those parts land.
"""
from rune_mermaid.canvas.code import split, reads_as_code
from rune_mermaid.canvas.cut import Point, Rect, Run
from rune_mermaid.canvas.geometry import bezier, contains_polygon
from rune_mermaid.canvas.model import Code, Scene, mono_size, room, title_font, CARD_PAD, TITLE_GAP
