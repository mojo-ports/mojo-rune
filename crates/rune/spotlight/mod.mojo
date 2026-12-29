# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/spotlight.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the spotlight shim (step 129.2). The Rust file is a glob re-export of rune_shell::spotlight;
# Mojo 1.3 has no `pub use`, so every public name of rune_shell.spotlight.mod is imported here explicitly.
"""Spotlight re-exports: the item model, argument validation and the non-platform index/delete helpers."""

from rune_shell.spotlight.mod import (
    DEFAULT_CONTENT_TYPE,
    PNG_SIGNATURE_LEN,
    SpotlightItem,
    effective_domain,
    is_valid_png_header,
    is_valid_thumbnail_url,
    normalize_optional,
    normalize_text,
    replace_domain_validate,
    spotlight_available,
    spotlight_delete,
    spotlight_delete_all,
    spotlight_delete_domain,
    spotlight_index,
    system_time_to_unix_secs,
    validate_domain,
    validate_id,
    validate_ids,
)
