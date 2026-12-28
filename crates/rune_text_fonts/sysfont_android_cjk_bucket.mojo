# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_tag_matches_cjk_bucket(
    lang: String, script: Optional[String], region: Optional[String], bucket: String
) -> Bool:
    """Match normalized Android language-tag fields against a CJK fallback bucket."""
    if bucket == "hans":
        return (script and script.value() == "hans") or (
            lang == "zh" and not script and (not region or region.value() == "cn" or region.value() == "sg")
        )
    if bucket == "hant":
        return (script and script.value() == "hant") or (
            lang == "zh" and not script and region and (region.value() == "tw" or region.value() == "hk" or region.value() == "mo")
        )
    if bucket == "hanthk":
        return lang == "zh" and region and (region.value() == "hk" or region.value() == "mo")
    if bucket == "jpan":
        return lang == "ja" or (script and (script.value() == "jpan" or script.value() == "hira" or script.value() == "kana"))
    if bucket == "kore":
        return lang == "ko" or (script and (script.value() == "kore" or script.value() == "hang"))
    return False
