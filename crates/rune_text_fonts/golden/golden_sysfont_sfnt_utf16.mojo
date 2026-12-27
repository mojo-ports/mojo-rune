# Rust-backed decoder fixtures from installed/sfnt.rs::decode_utf16_be.

@fieldwise_init
struct SfntUtf16Case(Movable):
    var raw: List[UInt8]
    var expected: Optional[String]


def sfnt_utf16_cases() -> List[SfntUtf16Case]:
    return [
        SfntUtf16Case(
            [UInt8(0), 0x49, 0, 0x6E, 0, 0x74, 0, 0x65, 0, 0x72],
            Optional[String]("Inter"),
        ),
        SfntUtf16Case(
            [UInt8(0xD8), 0x3D, 0xDE, 0x00],
            Optional[String]("😀"),
        ),
        SfntUtf16Case(
            [UInt8(0xD8), 0x00, 0, 0x41],
            Optional[String]("A"),
        ),
        SfntUtf16Case(
            [UInt8(0xDC), 0, 0, 0x42],
            Optional[String]("B"),
        ),
        SfntUtf16Case(
            [UInt8(0), 0, 0, 0x20, 0, 0x41, 0, 0, 0, 0x20],
            Optional[String]("A"),
        ),
        SfntUtf16Case([UInt8(0), 0], Optional[String]()),
        SfntUtf16Case([UInt8(0x41)], Optional[String]()),
        SfntUtf16Case([], Optional[String]()),
    ]
