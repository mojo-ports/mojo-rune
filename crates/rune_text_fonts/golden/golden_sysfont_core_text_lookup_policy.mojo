# Rust-backed cases from core_text.rs::family_paths and primary_mono_file.

from rune_text_fonts.sysfont_core_text_lookup_policy import (
    CORE_TEXT_LOOKUP_PUBLIC_FAMILY,
    CORE_TEXT_LOOKUP_SKIP,
    CORE_TEXT_LOOKUP_UI_FACE,
)


def core_text_lookup_policy_cases() -> List[Tuple[String, UInt8]]:
    return [
        ("System Font", CORE_TEXT_LOOKUP_UI_FACE),
        (".SF NS", CORE_TEXT_LOOKUP_UI_FACE),
        (".SF UI Mono", CORE_TEXT_LOOKUP_UI_FACE),
        (".SF NS Compact Rounded", CORE_TEXT_LOOKUP_UI_FACE),
        (".SF Arabic", CORE_TEXT_LOOKUP_SKIP),
        (".Hiragino Kaku Gothic Interface", CORE_TEXT_LOOKUP_SKIP),
        ("PingFang SC", CORE_TEXT_LOOKUP_PUBLIC_FAMILY),
        ("Arial", CORE_TEXT_LOOKUP_PUBLIC_FAMILY),
    ]
