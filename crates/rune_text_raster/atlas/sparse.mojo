# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/sparse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sparse atlas storage types and exact dirty-row helpers."""

from rune_text_raster.shared.sparse import (
    CpuSlot,
    DirtyRect,
    DrainResult,
    RowBand,
    SparseEntry,
    SparsePage,
    UploadBox,
    UploadRect,
    clamp_rows,
    ensure_rows,
    mark_dirty,
    no_band,
    union_rows,
)
