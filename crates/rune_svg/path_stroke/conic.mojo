# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/conic.rs.
# The conic port itself lives in rune_svg.path_conic (written with the path data model); this
# module exposes the path_stroke/conic surface under the upstream module path, without a copy.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rational quadratic (conic) primitives under the path_stroke module path."""

from rune_svg.path_conic import AutoQuads, Conic, auto_conic_to_quads, build_unit_arc
