# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/sort.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Re-export of the `rune_alloc` sort helpers, so `rune_core.sort` callers stay unchanged."""

from rune_alloc.alloc_sort import (
    f32_sort_key,
    f32_sort_key_bits,
    sort_u64,
    sort_u32,
    sort_usize,
    sort_by_u64_key_stable,
    sort_u64_u32_pairs,
    sort_u32_pairs,
    small_sort_unstable_by,
    apply_u64_key_permutation,
    PairU64U32,
)
