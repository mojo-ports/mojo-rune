# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/lower.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Group transform lookup for `ty == "tr"` items (lower.rs `find_group_transform`).

Split out of lower/mod.mojo (78.11) so that lower/masks.mojo and lower/layers.mojo can import it
without an import cycle through the layer stage in lower/mod.mojo.
"""

from rune_json.value import Value
from rune_vector.lottie.compose import TimeMap, TransformTracks, parse_transform
from rune_vector.lottie.parse import LowerCtx
from rune_vector.lottie.shared_types_78_6 import field_str
from rune_vector.track import Track
from rune_vector.transform import Transform2D


def find_group_transform(
    items: List[Value], time: TimeMap, mut ctx: LowerCtx
) -> Optional[TransformTracks]:
    """First `ty == "tr"` item's transform tracks, else the identity transform at opacity 1.
    None only on a budget failure (`ctx.error` is set)."""
    if not ctx.count_walk_steps(len(items)):
        return None
    for iv in items:
        if iv.is_object():
            var ty = field_str(iv, "ty")
            if ty and ty.value() == "tr":
                return parse_transform(Optional[Value](iv.copy()), time, ctx)
    return Optional[TransformTracks](
        TransformTracks(
            Track[Transform2D].constant(Transform2D.IDENTITY()),
            Track[Float32].constant(1.0),
        )
    )
