# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def is_android_generic_lang_for_script(lang: String, script: String) -> Bool:
    """Check Android's explicit generic-language/script pair table."""
    return (
        (lang == "ar" and script == "arab") or (lang == "he" and script == "hebr")
        or (lang == "iw" and script == "hebr") or (lang == "hi" and script == "deva")
        or (lang == "bn" and script == "beng") or (lang == "th" and script == "thai")
        or (lang == "lo" and script == "laoo") or (lang == "my" and script == "mymr")
        or (lang == "km" and script == "khmr") or (lang == "bo" and script == "tibt")
        or (lang == "am" and script == "ethi") or (lang == "ta" and script == "taml")
        or (lang == "te" and script == "telu") or (lang == "kn" and script == "knda")
        or (lang == "ml" and script == "mlym") or (lang == "gu" and script == "gujr")
        or (lang == "pa" and script == "guru") or (lang == "or" and script == "orya")
        or (lang == "si" and script == "sinh") or (lang == "ka" and script == "geor")
        or (lang == "hy" and script == "armn") or (lang == "el" and script == "grek")
    )
