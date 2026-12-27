# Rust-backed rows from installed/sfnt.rs Macintosh name-record decoding.

@fieldwise_init
struct SfntLegacyNameCase(Movable):
    var raw: List[UInt8]
    var expected: Optional[String]


def sfnt_legacy_name_cases() -> List[SfntLegacyNameCase]:
    return [
        SfntLegacyNameCase(
            [UInt8(0x41), 0, 0xE9, 0],
            Optional[String]("A\u00E9"),
        ),
        SfntLegacyNameCase(
            [UInt8(0x80)],
            Optional[String]("\u0080"),
        ),
        SfntLegacyNameCase(
            [UInt8(0), 0x20, 0x41, 0x20, 0],
            Optional[String]("A"),
        ),
        SfntLegacyNameCase([UInt8(0), 0, 0], Optional[String]()),
        SfntLegacyNameCase([UInt8(0x20), 0x09], Optional[String]()),
    ]
