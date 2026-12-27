# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/mmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.memory import Pointer

from rune_text_fonts.sysfont_file_policy import (
    MAX_FONT_FILE_BYTES,
    MMAP_THRESHOLD,
    checked_font_file_len,
    is_immutable_canonical_system_font_path,
)


struct SystemFontFile(Movable):
    """Owns bytes read from a font file or a private mapping of an immutable system file."""

    var _owned: List[UInt8]
    var _address: UInt
    var _length: Int

    def __init__(out self, var data: List[UInt8]):
        self._length = len(data)
        self._owned = data^
        self._address = 0

    def __init__(out self, *, unsafe_from_mapping: UInt, length: Int):
        self._owned = []
        self._address = unsafe_from_mapping
        self._length = length

    def __deinit__(deinit self):
        if self._address:
            external_call["rune_font_file_unmap", NoneType](self._address, self._length)

    def is_mapped(self) -> Bool:
        return self._address != 0

    def as_bytes(self) -> Span[UInt8, origin_of(self)]:
        var address = Int(self._address) if self._address else Int(self._owned.unsafe_ptr())
        var pointer = Pointer[UInt8, origin_of(self)](unsafe_from_address=address)
        return Span(unsafe_ptr=pointer, length=self._length)


struct _Descriptor(Movable):
    var ref_: UInt
    var symlink_error: Bool

    def __init__(out self, path: String, nofollow: Bool):
        var c_path = path + "\0"
        var symlink = Int32(0)
        self.ref_ = external_call["rune_font_file_open", UInt](
            c_path.as_bytes().unsafe_ptr(), Int32(nofollow), Pointer(to=symlink)
        )
        self.symlink_error = symlink != 0

    def __deinit__(deinit self):
        external_call["rune_font_file_close", NoneType](self.ref_)

    def checked_length(self) -> Optional[Int]:
        return checked_font_file_len(external_call["rune_font_file_size", UInt64](self.ref_))

    def canonical_path(self, path: String) -> Optional[String]:
        var c_path = path + "\0"
        return _take_string(external_call["rune_font_file_canonical_path", UInt](
            self.ref_, c_path.as_bytes().unsafe_ptr()
        ))


def _take_string(address: UInt) -> Optional[String]:
    if not address:
        return None
    var pointer = Pointer[UInt8, ImmAnyOrigin](unsafe_from_address=Int(address))
    var length = external_call["strlen", Int](pointer)
    var result = Optional[String]()
    try:
        result = String(from_utf8=Span(unsafe_ptr=pointer, length=length))
    except:
        pass
    external_call["free", NoneType](address)
    return result^


def _map_or_read(file: _Descriptor, length: Int, allow_mapping: Bool) -> Optional[SystemFontFile]:
    if allow_mapping:
        var address = external_call["rune_font_file_map", UInt](file.ref_, length)
        if address:
            return SystemFontFile(unsafe_from_mapping=address, length=length)

    var data = List[UInt8](capacity=length)
    var buffer = List[UInt8](length=64 * 1024, fill=0)
    while True:
        var count = min(len(buffer), MAX_FONT_FILE_BYTES + 1 - len(data))
        var got = external_call["rune_font_file_read", Int](file.ref_, buffer.unsafe_ptr(), count)
        if got < 0 or got > MAX_FONT_FILE_BYTES - len(data):
            return None
        if got == 0:
            if not data:
                return None
            return SystemFontFile(data^)
        data.extend(Span(buffer)[:got])


def load_file(path: String) -> Optional[SystemFontFile]:
    """Opens a regular font file and maps it only when its path is immutable."""
    if not path or "\0" in path:
        return None
    var file = _Descriptor(path, True)
    if file.ref_:
        var length = file.checked_length()
        if not length:
            return None
        var allow_mapping = False
        if length.value() >= MMAP_THRESHOLD:
            var live_path = file.canonical_path(path)
            allow_mapping = live_path and is_immutable_canonical_system_font_path(live_path.value())
        return _map_or_read(file, length.value(), allow_mapping)
    if not file.symlink_error:
        return None

    var c_path = path + "\0"
    var canonical = _take_string(external_call["realpath", UInt](c_path.as_bytes().unsafe_ptr(), UInt(0)))
    if canonical and is_immutable_canonical_system_font_path(canonical.value()):
        var target = _Descriptor(canonical.value(), True)
        if target.ref_:
            var length = target.checked_length()
            if not length:
                return None
            return _map_or_read(target, length.value(), length.value() >= MMAP_THRESHOLD)
    var target = _Descriptor(path, False)
    if not target.ref_:
        return None
    var length = target.checked_length()
    if not length:
        return None
    return _map_or_read(target, length.value(), False)
