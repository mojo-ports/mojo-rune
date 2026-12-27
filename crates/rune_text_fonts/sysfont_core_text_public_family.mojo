# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.sys import size_of

from rune_text_fonts.sysfont_core_text import (
    CFRef,
    _OwnedCF,
    _Pool,
    _array_len,
    _attribute,
    _is_type,
    _item,
    _key,
    _string,
)


comptime MAX_PUBLIC_FAMILY_ENTRIES = 64
comptime MAX_PUBLIC_FAMILY_BYTES = 16 * 1024


@fieldwise_init
struct _Entry(Copyable):
    var key: String
    var family: Optional[String]
    var cost: Int


struct PublicFamilyCache(Movable):
    """Caches the first public family in a font file, including a missing family."""

    var _entries: List[_Entry]
    var _bytes: Int

    def __init__(out self):
        self._entries = []
        self._bytes = 0

    def is_empty(self) -> Bool:
        return self._entries.capacity() == 0

    def get(self, key: String) -> Optional[Optional[String]]:
        for entry in self._entries:
            if entry.key == key:
                return Optional[Optional[String]](entry.family.copy())
        return None

    def insert(mut self, var key: String, var family: Optional[String]):
        for entry in self._entries:
            if entry.key == key:
                return
        # Match upstream's budget of two boxed string slices plus their contents.
        var cost = 4 * size_of[UInt]() + key.byte_length()
        if family:
            cost += family.value().byte_length()
        if cost > MAX_PUBLIC_FAMILY_BYTES:
            return
        while len(self._entries) >= MAX_PUBLIC_FAMILY_ENTRIES or self._bytes + cost > MAX_PUBLIC_FAMILY_BYTES:
            var oldest = self._entries.pop(0)
            self._bytes -= oldest.cost
        self._entries.append(_Entry(key^, family^, cost))
        self._bytes += cost

    def _public_family_url(mut self, url: CFRef) -> Optional[String]:
        if not _is_type["CFURLGetTypeID"](url):
            return None
        var raw_key = _OwnedCF(external_call["CFURLCopyFileSystemPath", CFRef](url, Int(0)))
        var has_key = _is_type["CFStringGetTypeID"](raw_key.ref_)
        var key = _string(raw_key.ref_)
        raw_key^.close()
        if not has_key:
            return _scan_public_family(url)
        var cached = self.get(key)
        if cached:
            return cached.value().copy()
        var family = _scan_public_family(url)
        self.insert(key^, family.copy())
        return family^

    def public_family(mut self, font: CFRef) -> Optional[String]:
        """Finds a public family in the file of a live CTFont."""
        var pool = _Pool()
        var url = _attribute["CTFontCopyAttribute"](font, _key("kCTFontURLAttribute"))
        var family = self._public_family_url(url.ref_)
        url^.close()
        pool^.close()
        return family^

    def public_family_for_path(mut self, path: String) -> Optional[String]:
        """Finds a public family in a font file without instantiating a CTFont."""
        if not path:
            return None
        var pool = _Pool()
        var bytes = path.as_bytes()
        var url = _OwnedCF(external_call["CFURLCreateFromFileSystemRepresentation", CFRef](
            UInt(0), bytes.unsafe_ptr(), len(bytes), UInt8(0)
        ))
        var family = self._public_family_url(url.ref_)
        url^.close()
        pool^.close()
        return family^


def _scan_public_family(url: CFRef) -> Optional[String]:
    var faces = _OwnedCF(external_call["CTFontManagerCreateFontDescriptorsFromURL", CFRef](url))
    var family_key = _key("kCTFontFamilyNameAttribute")
    var found = Optional[String]()
    for i in range(_array_len(faces.ref_)):
        var descriptor = _item(faces.ref_, i)
        if not _is_type["CTFontDescriptorGetTypeID"](descriptor):
            continue
        var raw_name = _attribute["CTFontDescriptorCopyAttribute"](descriptor, family_key)
        var name = _string(raw_name.ref_)
        raw_name^.close()
        if name and not name.startswith("."):
            found = name^
            break
    faces^.close()
    return found^
