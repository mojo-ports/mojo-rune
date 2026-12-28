# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def cached_family_ids_heap_bytes_64(ids: List[UInt32]) -> UInt64:
    """Match Rust cached_ids_heap_bytes on 64-bit targets (Arc header plus u32 payload)."""
    if not ids:
        return UInt64(0)
    return UInt64(16 + len(ids) * 4)
