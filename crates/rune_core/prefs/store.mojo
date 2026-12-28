# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prefs kept as one JSON entry in a string key-value store (the web's `localStorage`).

Partly ported. Ported: `key(app_id)`, the entry name `rune.prefs.<app id>`.
Not ported (named in the part's State): the `StringStore` trait and `Keyed` holder (upstream stores a
`Box<dyn StringStore>`, and Mojo 1.3 has no trait objects), `try_load`/`save`/`clear` over it, the
`classify_*` error helpers (they need `prefs/web_storage.rs`, not ported), and `LocalStorage`
(wasm32 only, no native equivalent).
"""

from rune_core.dirs import sanitize


def key(app_id: String) -> String:
    """The key an app's settings sit under: `rune.prefs.<app id>`, the id cleaned as a folder name
    would be so it matches the native store's folder."""
    return "rune.prefs." + sanitize(app_id)
