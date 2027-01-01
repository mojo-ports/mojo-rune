# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/labels.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the labels shim (step 129.1). The Rust file is a glob re-export of rune_el::labels; Mojo 1.3 has
# no `pub use`, so every public name of rune_el.labels is imported here explicitly.
"""The words Rune puts on screen (`Label`, `english`) and the app's names for them (`Labels`)."""

from rune_el.labels import (
    Label,
    Namer,
    english,
    Labels,
)
