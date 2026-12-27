# Rust-backed cases from direct_write.rs::locale_name and rune_core::com::dwrite::to_wide.

@fieldwise_init
struct DirectWriteLocaleCase(Movable):
    var locale: Optional[String]
    var user_locale: Optional[String]
    var expected: List[UInt16]


def directwrite_locale_cases() -> List[DirectWriteLocaleCase]:
    return [
        DirectWriteLocaleCase(Optional[String]("zh"), Optional[String]("de-DE"), [122, 104, 45, 67, 78, 0]),
        DirectWriteLocaleCase(Optional[String]("ZH"), Optional[String](), [122, 104, 45, 67, 78, 0]),
        DirectWriteLocaleCase(Optional[String]("zh-Hant"), Optional[String](), [122, 104, 45, 72, 97, 110, 116, 0]),
        DirectWriteLocaleCase(Optional[String](""), Optional[String]("fr-FR"), [UInt16(0)]),
        DirectWriteLocaleCase(Optional[String]("en-US"), Optional[String]("fr-FR"), [101, 110, 45, 85, 83, 0]),
        DirectWriteLocaleCase(Optional[String](), Optional[String]("de-DE"), [100, 101, 45, 68, 69, 0]),
        DirectWriteLocaleCase(Optional[String](), Optional[String](), [101, 110, 45, 85, 83, 0]),
        DirectWriteLocaleCase(Optional[String]("x😀"), Optional[String](), [120, 0xD83D, 0xDE00, 0]),
    ]
