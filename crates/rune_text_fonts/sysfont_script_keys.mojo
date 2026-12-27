# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/coverage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_types.engine_types import ByteTag
from rune_unicode.lib import script as unicode_script
from rune_unicode.script import Script as UnicodeScript
from rune_text_types.tt_locale import FallbackKey, Language, Script, language_parse


def script_tags(chars: List[UInt32]) -> List[ByteTag]:
    """Returns distinct non-neutral ISO 15924 script tags in first-use order."""
    var seen = List[Bool](length=UnicodeScript.COUNT, fill=False)
    var tags = List[ByteTag]()
    for ch in chars:
        var script = unicode_script(ch)
        var index = Int(script.to_u8())
        if seen[index] or script.is_neutral():
            continue
        seen[index] = True
        var bytes = Script.from_str(script.iso15924_tag()).to_bytes()
        if bytes not in tags:
            tags.append(bytes)
    return tags^


def canonical_script_cache_key(script: ByteTag, locale: Optional[String]) -> Tuple[ByteTag, Optional[Language]]:
    """Uses Rune's fallback locale rules to share equivalent Fontconfig cache keys."""
    var language = language_parse(locale.value()) if locale else Optional[Language]()
    var key = FallbackKey(Script.from_bytes(script), language)
    return (script, key.locale())
