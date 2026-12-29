# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/open_url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the open_url shim (step 129.2). The Rust file is a glob re-export of rune_shell::open_url;
# Mojo 1.3 has no `pub use`, so every public name of rune_shell.open_url.mod is imported here explicitly.
"""Open-url re-exports: the pure percent-encoding helper for non-ASCII link bytes."""

from rune_shell.open_url.mod import (
    encode_outside_host,
)
