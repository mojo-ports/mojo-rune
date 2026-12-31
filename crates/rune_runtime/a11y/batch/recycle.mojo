# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/batch/recycle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Recycled batch buffers for the accessibility commit batch.

The types are the shared types of part 90.2 (`shared_types_90_2.mojo`), imported here rather
than defined, as the 90.23 part requires. Node elements are generic, so part 90.15's
`BatchNode` plugs in without a change here.
"""

from rune_runtime.shared_types_90_2 import (
    BatchGeomPatch,
    LocalAffine,
    LocalRect,
    MAX_RECYCLED_BATCH_CAP,
    RecycledBatchBufs,
)
