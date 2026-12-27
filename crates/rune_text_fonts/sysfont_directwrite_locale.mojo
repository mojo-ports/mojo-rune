# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/direct_write.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def _to_wide_nul(text: String) -> List[UInt16]:
    var out = List[UInt16]()
    for cp in text.codepoints():
        var scalar = UInt32(cp)
        if scalar <= UInt32(0xFFFF):
            out.append(UInt16(scalar))
        else:
            var value = scalar - UInt32(0x10000)
            out.append(UInt16(UInt32(0xD800) + (value >> UInt32(10))))
            out.append(UInt16(UInt32(0xDC00) + (value & UInt32(0x3FF))))
    out.append(UInt16(0))
    return out^


def directwrite_locale_name(locale: Optional[String], user_locale: Optional[String]) -> List[UInt16]:
    if locale:
        var tag = locale.value()
        if not tag:
            return [UInt16(0)]
        if tag.lower() == "zh":
            return _to_wide_nul("zh-CN")
        return _to_wide_nul(tag)
    if user_locale:
        return _to_wide_nul(user_locale.value())
    return _to_wide_nul("en-US")
