# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_windows_zh_locale import is_simplified_chinese_locale


def windows_primary_files_for_locale(locale: Optional[String]) -> Optional[List[String]]:
    """Return the primary upright Windows font candidates for bundled CJK locales."""
    if not locale:
        return None
    if is_simplified_chinese_locale(locale):
        return Optional[List[String]](["msyh.ttc", "msyh.ttf"])
    var language = String("")
    var found = False
    for part in locale.value().replace("_", "-").split("-"):
        if part:
            language = part.lower()
            found = True
            break
    if not found:
        return None
    if language == "zh":
        return Optional[List[String]](["msjh.ttc", "msjh.ttf"])
    if language == "ja":
        return Optional[List[String]](["YuGothR.ttc", "YuGothM.ttc", "meiryo.ttc"])
    if language == "ko":
        return Optional[List[String]](["malgun.ttf"])
    return None
