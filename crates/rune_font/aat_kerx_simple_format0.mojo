# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Apply format-0 pair values to enabled adjacent glyphs."""

from rune_font.aat_kerx_format0 import aat_kerx_format0_pair


def _kerx_enabled(clusters: Span[UInt32, _], cluster: UInt32) -> Bool:
    for item in clusters:
        if item == cluster:
            return True
    return False


def aat_kerx_simple_format0(
    body: Span[UInt8, _],
    ids: Span[UInt16, _],
    clusters: Span[UInt32, _],
    enabled_clusters: Span[UInt32, _],
    initial_x_advance: Span[Float32, _],
    initial_y_offset: Span[Float32, _],
    cross_stream: Bool,
) -> Tuple[List[Float32], List[Float32]]:
    var count = min(len(ids), len(clusters), len(initial_x_advance), len(initial_y_offset))
    var x_advance = List[Float32]()
    var y_offset = List[Float32]()
    for i in range(count):
        x_advance.append(initial_x_advance[i])
        y_offset.append(initial_y_offset[i])
    for i in range(count - 1):
        if not _kerx_enabled(enabled_clusters, clusters[i]) or not _kerx_enabled(enabled_clusters, clusters[i + 1]):
            continue
        var value = aat_kerx_format0_pair(body, ids[i], ids[i + 1])
        if not value or value.value() == 0:
            continue
        if cross_stream:
            y_offset[i + 1] = Float32(value.value())
        else:
            x_advance[i] += Float32(value.value())
    return (x_advance^, y_offset^)
