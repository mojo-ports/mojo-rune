# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_xml_attr_value(
    attrs: List[Tuple[String, String]], key: String
) -> Optional[String]:
    """Return the first exact, case-sensitive attribute match."""
    for attr_key, value in attrs:
        if attr_key == key:
            return Optional[String](value.copy())
    return Optional[String]()
