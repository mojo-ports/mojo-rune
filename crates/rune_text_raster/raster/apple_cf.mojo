# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_cf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreFoundation data bridge for font blobs."""

from rune_objc.cf.values import CFData
from rune_objc.cf.mod import CfRef
from rune_text_fonts.fonts_blob import FontBlob


def font_data(blob: FontBlob) -> Optional[CfRef[CFData]]:
    """Returns CFData for the font bytes.

    Mojo owns font bytes in a value `List`, so this bridge copies into CFData rather than
    exporting a pointer whose lifetime Rust would tie to an Arc-backed allocator.
    """
    if len(blob.data) == 0 or len(blob.data) > 0x7FFFFFFF:
        return None
    return Optional[CfRef[CFData]](CFData.from_bytes(blob.data.copy()))
