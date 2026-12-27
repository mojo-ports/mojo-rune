# Rust-backed expected order from system_fonts/apple_names_tests.rs.

@fieldwise_init
struct AppleFallbackFilesCase(Movable):
    var own: Optional[String]
    var family: String
    var by_name: List[String]
    var expected: List[String]


def apple_fallback_files_cases() -> List[AppleFallbackFilesCase]:
    return [
        AppleFallbackFilesCase(
            Optional[String]("W4.ttc"),
            "Hiragino Sans",
            ["W3.ttc", "W4.ttc"],
            ["W4.ttc", "W3.ttc"],
        ),
        AppleFallbackFilesCase(
            Optional[String]("/System//Library/./Fonts/Core/SFArabic.ttf"),
            "Public Family",
            ["/System/Library/Fonts/Core/SFArabic.ttf", "/System/Library/Fonts/Core/SFArabic-Alt.ttf"],
            ["/System//Library/./Fonts/Core/SFArabic.ttf", "/System/Library/Fonts/Core/SFArabic-Alt.ttf"],
        ),
        AppleFallbackFilesCase(
            Optional[String](),
            "Hiragino Sans",
            ["W3.ttc", "W4.ttc"],
            ["W3.ttc", "W4.ttc"],
        ),
        AppleFallbackFilesCase(
            Optional[String]("/System/Library/Fonts/Core/SFArabic.ttf"),
            ".SF Arabic",
            ["/Other/Arabic.ttc"],
            ["/System/Library/Fonts/Core/SFArabic.ttf"],
        ),
        AppleFallbackFilesCase(Optional[String](), ".PingFang UI SC", ["/Fonts/PingFang.ttc"], []),
    ]
