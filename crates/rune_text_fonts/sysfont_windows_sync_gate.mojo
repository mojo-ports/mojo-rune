# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def should_sync_windows_primary(async_load_enabled: Bool, frame_counting: Bool) -> Bool:
    """Permit synchronous primary mapping only during the async loader's first frame."""
    return async_load_enabled and frame_counting
