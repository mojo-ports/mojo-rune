# Ported from Rune (https://github.com/anomalyco/rune), system_fonts.rs::LINUX_SYMBOL_FAMILIES.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def linux_symbol_family_names() -> List[String]:
    """Linux text-symbol family candidates in upstream lookup order."""
    return [
        String("DejaVu Sans"),
        String("Noto Sans"),
        String("Noto Sans Symbols 2"),
        String("Noto Sans Symbols2"),
        String("Noto Sans Symbols"),
        String("DejaVu Sans Mono"),
        String("Noto Color Emoji"),
    ]
