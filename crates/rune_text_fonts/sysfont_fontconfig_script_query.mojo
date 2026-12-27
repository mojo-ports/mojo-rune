# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.memory import Pointer

from rune_text_fonts.collection import to_lowercase_owned
from rune_text_fonts.fonts_util import decode_at
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem
from rune_text_fonts.sysfont_fontconfig_generic import _family_match
from rune_text_fonts.sysfont_fontconfig_samples import preferred_otlayout_tag, script_sample
from rune_text_fonts.sysfont_fontconfig_selection import FallbackCandidate, capability_has_otlayout, select_fallback_candidate
from rune_text_types.tt_locale import FallbackKey, Language, Script


def _string(address: UInt) -> String:
    var ptr = Pointer[UInt8, ImmAnyOrigin](unsafe_from_address=Int(address))
    var length = external_call["strlen", Int](ptr)
    return String(from_utf8_lossy=Span(unsafe_ptr=ptr, length=length))


struct FontconfigScriptQuery(Movable):
    """Keeps a Fontconfig configuration for script-and-locale fallback queries."""

    var _query: UInt

    def __init__(out self, library_override: String = ""):
        self._query = 0
        if "\0" not in library_override:
            var library = library_override + "\0"
            self._query = external_call["rune_fc_script_query_open", UInt](library.as_bytes().unsafe_ptr())

    def __deinit__(deinit self):
        external_call["rune_fc_script_query_close", NoneType](self._query)

    def is_available(self) -> Bool:
        return self._query != 0

    def _has_otlayout(self, tag: String) -> Bool:
        var index = Int32(0)
        while True:
            var capability = external_call["rune_fc_script_query_capability", UInt](self._query, index)
            if not capability:
                return False
            if capability_has_otlayout(_string(capability), tag):
                return True
            if index == Int32.max:
                return False
            index += 1

    def fallback_family_files(
        mut self, system: FontconfigSystem, script: Script, locale: Optional[Language]
    ) -> List[String]:
        if not self._query:
            return []
        var language = FallbackKey(script, locale).locale_str()
        var c_locale = language.or_else("") + "\0"
        var sample = script_sample(script).or_else("")
        var bytes = sample.as_bytes()
        var points = List[UInt32]()
        var offset = 0
        while offset < len(bytes):
            var ch, length = decode_at(bytes, offset)
            points.append(ch)
            offset += length
        var sample_len = UInt32(0)
        if not external_call["rune_fc_script_query_begin", Int32](
            self._query, c_locale.as_bytes().unsafe_ptr(), points.unsafe_ptr(), len(points), Pointer(to=sample_len)
        ):
            return []

        var preferred = preferred_otlayout_tag(script)
        var best_coverage = UInt32(0)
        var candidates = List[FallbackCandidate]()
        while True:
            var covered = UInt32(0)
            var family = external_call["rune_fc_script_query_next", UInt](self._query, Pointer(to=covered))
            if not family:
                break
            var index = system.aliases.get(to_lowercase_owned(_string(family)), -1)
            covered = min(covered, sample_len)
            if index < 0 or covered < best_coverage:
                continue
            var shaped = preferred and self._has_otlayout(preferred.value())
            candidates.append(FallbackCandidate(index, shaped, covered))
            best_coverage = covered
            if covered == sample_len and (not preferred or shaped):
                break
        external_call["rune_fc_script_query_end", NoneType](self._query)

        var chosen = select_fallback_candidate(candidates, sample_len, Bool(preferred))
        if chosen:
            return _family_match(system.families[chosen.value()]).paths.copy()
        return []
