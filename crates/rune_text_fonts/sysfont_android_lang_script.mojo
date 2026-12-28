# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_default_script_for_lang(lang: String) -> Optional[String]:
    """Return the default ISO 15924 script for Android fallback language selection."""
    if lang == "ar" or lang == "fa" or lang == "ur" or lang == "ps" or lang == "ug":
        return Optional[String]("arab")
    if lang == "he" or lang == "iw" or lang == "yi":
        return Optional[String]("hebr")
    if lang == "hi" or lang == "mr" or lang == "ne" or lang == "sa":
        return Optional[String]("deva")
    if lang == "bn" or lang == "as":
        return Optional[String]("beng")
    if lang == "th":
        return Optional[String]("thai")
    if lang == "lo":
        return Optional[String]("laoo")
    if lang == "my":
        return Optional[String]("mymr")
    if lang == "km":
        return Optional[String]("khmr")
    if lang == "bo":
        return Optional[String]("tibt")
    if lang == "am" or lang == "ti":
        return Optional[String]("ethi")
    if lang == "ta":
        return Optional[String]("taml")
    if lang == "te":
        return Optional[String]("telu")
    if lang == "kn":
        return Optional[String]("knda")
    if lang == "ml":
        return Optional[String]("mlym")
    if lang == "gu":
        return Optional[String]("gujr")
    if lang == "pa":
        return Optional[String]("guru")
    if lang == "or":
        return Optional[String]("orya")
    if lang == "si":
        return Optional[String]("sinh")
    if lang == "ka":
        return Optional[String]("geor")
    if lang == "hy":
        return Optional[String]("armn")
    if lang == "el":
        return Optional[String]("grek")
    if lang == "ru" or lang == "uk" or lang == "bg" or lang == "sr" or lang == "be":
        return Optional[String]("cyrl")
    if lang == "ja":
        return Optional[String]("jpan")
    if lang == "ko":
        return Optional[String]("kore")
    if lang == "zh":
        return Optional[String]("hani")
    return Optional[String]()
