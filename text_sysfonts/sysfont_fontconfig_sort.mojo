# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.memory import Pointer


struct FontconfigGenericQuery(Movable):
    """A Fontconfig configuration reused across generic-family sort requests."""

    var _query: UInt

    def __init__(out self, library_override: String = ""):
        self._query = 0
        if "\0" not in library_override:
            var library = library_override + "\0"
            self._query = external_call["rune_fc_generic_query_open", UInt](library.as_bytes().unsafe_ptr())

    def __deinit__(deinit self):
        external_call["rune_fc_generic_query_close", NoneType](self._query)

    def is_available(self) -> Bool:
        return self._query != 0

    def prepared_names(mut self, generic: String) -> List[String]:
        """Returns the primary FC_FAMILY of each prepared pattern in FcFontSort order."""
        var names = List[String]()
        if not self._query or "\0" in generic:
            return names^
        var name = generic + "\0"
        if not external_call["rune_fc_generic_query_begin", Int32](self._query, name.as_bytes().unsafe_ptr()):
            return names^
        while True:
            var address = external_call["rune_fc_generic_query_next", UInt](self._query)
            if not address:
                break
            var ptr = Pointer[UInt8, ImmAnyOrigin](unsafe_from_address=Int(address))
            var length = external_call["strlen", Int](ptr)
            names.append(String(from_utf8_lossy=Span(unsafe_ptr=ptr, length=length)))
        return names^
