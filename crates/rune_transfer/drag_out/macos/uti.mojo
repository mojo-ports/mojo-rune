# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/macos/uti.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tag to UTI mapping for drag sources (macOS): MIME types and filename extensions.

Deviation: upstream returns an `NSPasteboardType` object; here the UTI is an `Optional[String]`.
The lookup itself (`UTType`, then CoreServices) is shared with the clipboard side in
`clipboard/macos/uti.mojo`, and is not repeated here.
"""

from rune_transfer.clipboard.macos.uti import TAG_EXTENSION, TAG_MIME, tag_to_uti


def mime_to_uti(mime: String) -> Optional[String]:
    """A UTI conforming to `public.data` for `mime` (`UTType`, then CoreServices)."""
    return tag_to_uti(TAG_MIME, mime)


def ext_to_uti(ext: String) -> Optional[String]:
    """A UTI conforming to `public.data` for a filename extension."""
    return tag_to_uti(TAG_EXTENSION, ext)
