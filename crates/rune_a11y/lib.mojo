# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root of rune_a11y. Only the geometry part is ported so far; the other modules
(tree, text, long_text, model, roles, filter) are added by later parts and re-exported here."""

from rune_a11y.geometry import Affine, Point, Rect, Size, Vec2
