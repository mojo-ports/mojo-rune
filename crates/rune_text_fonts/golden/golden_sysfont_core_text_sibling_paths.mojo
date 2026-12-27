# Rust-backed cases from core_text.rs::system_face_paths.

from rune_text_fonts.sysfont_apple_names import SYSTEM_UI, SYSTEM_UI_MONO, SYSTEM_UI_SIBLING, SystemFace


@fieldwise_init
struct CoreTextSiblingPathsCase(Movable):
    var kind: UInt8
    var sibling: String
    var ui_path: String
    var italic_path: String
    var available_paths: List[String]
    var expected: List[String]


def core_text_sibling_paths_cases() -> List[CoreTextSiblingPathsCase]:
    return [
        CoreTextSiblingPathsCase(
            SYSTEM_UI, "", "/Fonts/SFNS.ttf", "/Fonts/SFNSItalic.ttf", [],
            ["/Fonts/SFNS.ttf", "/Fonts/SFNSItalic.ttf"],
        ),
        CoreTextSiblingPathsCase(
            SYSTEM_UI, "", "/Fonts/SFNS.ttf", "/Fonts/SFNS.ttf", [], ["/Fonts/SFNS.ttf"],
        ),
        CoreTextSiblingPathsCase(
            SYSTEM_UI_MONO, "Mono", "/Fonts/SFNS.ttc", "",
            ["/Fonts/SFNSMono.ttf", "/Fonts/SFNSMonoItalic.ttf"],
            ["/Fonts/SFNSMono.ttf", "/Fonts/SFNSMonoItalic.ttf"],
        ),
        CoreTextSiblingPathsCase(
            SYSTEM_UI_SIBLING, "Compact Rounded", "/Fonts/SFUI.ttc", "",
            ["/Fonts/SFUICompactRounded.ttf"], ["/Fonts/SFUICompactRounded.ttf"],
        ),
        CoreTextSiblingPathsCase(SYSTEM_UI_MONO, "Mono", "/Fonts/SFNS.ttc", "", [], []),
        CoreTextSiblingPathsCase(SYSTEM_UI_MONO, "Mono", "", "", ["SFNSMono.ttf"], []),
    ]
