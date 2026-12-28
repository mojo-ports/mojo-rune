# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_blob_cache import PreloadedSystemFont
from rune_text_fonts.sysfont_preload import SystemFontPreloader


def register_preloaded_system_fonts(
    mut collection: FontCollection, entries: List[PreloadedSystemFont]
) -> Int:
    """Register preloaded platform font blobs into a collection, returning registered groups."""
    var registered = 0
    for entry in entries:
        var bytes = List[UInt8](entry.blob.as_bytes())
        registered += len(collection.register_blob(entry.blob.id(), bytes^, None))
    return registered


def preload_and_register_system_fallback[apple: Bool](
    mut preloader: SystemFontPreloader[apple],
    mut collection: FontCollection,
    chars: List[UInt32],
    locale: Optional[String],
    mut ids: BlobIds,
    cap: UInt = UInt.max,
) -> Int:
    """Resolve platform fallback files, preload them, and register their faces in the collection."""
    var entries = preloader.preload_fallback_entries(chars, locale, ids, cap)
    return register_preloaded_system_fonts(collection, entries)
