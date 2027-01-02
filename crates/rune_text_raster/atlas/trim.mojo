# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/trim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Row-aware CPU shadow trimming helpers for glyph atlas pages.

Mojo Lists do not expose allocated capacity. These helpers preserve bytes that can still be live,
discard bytes outside the required row range after eviction, and report logical bytes only.
"""

from std.collections import List, Optional
from rune_paint.atlas import ATLAS_SIZE, AtlasCpuResidency
from rune_text_raster.shared.sparse import RowBand, union_rows

comptime ATLAS_CPU_START_ROWS: Int = 128


def _row_band(rows: Optional[Tuple[UInt32, UInt32]]) -> RowBand:
    if not rows:
        return RowBand(False, 0, 0)
    var value = rows.value()
    return RowBand(True, Int(value[0]), Int(value[1]))


def _used_rows(used: Optional[Tuple[UInt32, UInt32]], dirty: Optional[Tuple[UInt32, UInt32]]) -> Int:
    var band = union_rows(_row_band(used), _row_band(dirty))
    if not band.present:
        return 0
    return band.y1


def _target_rows(used_rows: Int) -> Int:
    var rows = min(max(used_rows, ATLAS_CPU_START_ROWS), Int(ATLAS_SIZE))
    var rounded = 1
    while rounded < rows:
        rounded *= 2
    return min(rounded, Int(ATLAS_SIZE))


def shrink_page_data(
    mut data: List[UInt8],
    used: Optional[Tuple[UInt32, UInt32]],
    dirty: Optional[Tuple[UInt32, UInt32]],
    evicted: Bool,
) -> Bool:
    """Shrinks an evicted page to live rows and returns the updated evicted flag."""
    if not evicted:
        return False
    var rows = _used_rows(used, dirty)
    if rows == 0:
        data = List[UInt8]()
        return False
    var bytes = _target_rows(rows) * Int(ATLAS_SIZE)
    if len(data) > bytes:
        data.resize(bytes, 0)
    return False


def logical_page_residency(
    data: List[UInt8],
    used: Optional[Tuple[UInt32, UInt32]],
    dirty: Optional[Tuple[UInt32, UInt32]],
) -> AtlasCpuResidency:
    """Logical page bytes; capacity-only pinned/evictable estimates are unavailable in Mojo."""
    var allocated = UInt64(len(data))
    var rows = _used_rows(used, dirty)
    var live = min(UInt64(rows) * UInt64(ATLAS_SIZE), allocated)
    return AtlasCpuResidency(
        allocated,
        live,
        allocated,
        UInt64(0),
        UInt32(1 if allocated > 0 else 0),
    )

