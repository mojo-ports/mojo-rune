# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root of rune_i18n: re-exports the modules ported so far.

Port notes: upstream declares its modules (`catalog`, `cldr`, `codegen`, `format`, `i18n`, `icu`, `loader`,
`locale`, `packed_keys`, `tz`, and the `cfg` gates) and re-exports them. Only the modules of this part
(`decimal`, `system`, `template`) are wired here; the others are added by their own parts (82.1, 82.2,
82.4 to 82.12 and 57.x). Upstream's `web_intl` (wasm32 only) is not ported.
"""

from rune_i18n.decimal import Decimal, DECIMAL_PARSE_ERROR, FloatPrecision, Sign
from rune_i18n.system import system_languages
from rune_i18n.template import Part, parts, render, render_with_fallback
