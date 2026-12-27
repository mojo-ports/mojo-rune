# Rust-backed expected rows from system_fonts/apple_names.rs.

from rune_text_fonts.sysfont_apple_names import SYSTEM_UI, SYSTEM_UI_MONO, SYSTEM_UI_SIBLING, SystemFace


def system_family_cases() -> List[Tuple[String, Optional[SystemFace]]]:
    return [
        ("System Font", Optional[SystemFace](SystemFace(SYSTEM_UI, ""))),
        (".SF NS", Optional[SystemFace](SystemFace(SYSTEM_UI, ""))),
        (".SF UI", Optional[SystemFace](SystemFace(SYSTEM_UI, ""))),
        (".SF NS Mono", Optional[SystemFace](SystemFace(SYSTEM_UI_MONO, "Mono"))),
        (".SF UI Mono", Optional[SystemFace](SystemFace(SYSTEM_UI_MONO, "Mono"))),
        (".SF NS Rounded", Optional[SystemFace](SystemFace(SYSTEM_UI_SIBLING, "Rounded"))),
        (".SF UI Symbols", Optional[SystemFace](SystemFace(SYSTEM_UI_SIBLING, "Symbols"))),
        (".SF NS Symbols Display", Optional[SystemFace](SystemFace(SYSTEM_UI_SIBLING, "Symbols Display"))),
        ("System", Optional[SystemFace]()),
        (".SF", Optional[SystemFace]()),
        (".SFNS", Optional[SystemFace]()),
        (".SF NS ", Optional[SystemFace]()),
        (".SF NS  ", Optional[SystemFace]()),
        (".SF NSMono", Optional[SystemFace]()),
    ]
