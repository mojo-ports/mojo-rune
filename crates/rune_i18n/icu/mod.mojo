# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/icu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ICU MessageFormat entry point (the `icu` module of upstream `icu.rs`).

Port notes: only the module boundary is ported in this part. `validate_icu` and `render` (the
template parser and the plural / select evaluator, ~800 upstream lines) are not ported yet. The
decimal offset helper lives in `decimal_offset.mojo` and is re-exported here as
`subtract_decimal_offset`.
"""

from rune_i18n.icu.decimal_offset import subtract_decimal_offset
