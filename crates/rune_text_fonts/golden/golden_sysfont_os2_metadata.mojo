# Rust-backed OS/2 metadata fixtures from installed/sfnt.rs.

@fieldwise_init
struct Os2MetadataCase(Movable):
    var table: List[UInt8]
    var weight: Optional[UInt16]
    var monospace: Bool


def _set_weight(mut table: List[UInt8], weight: UInt16):
    table[4] = UInt8(weight >> UInt16(8))
    table[5] = UInt8(weight & UInt16(0xFF))


def os2_metadata_cases() -> List[Os2MetadataCase]:
    var short = List[UInt8](length=5, fill=0)
    var invalid = List[UInt8](length=42, fill=0)
    _set_weight(invalid, UInt16(1001))
    invalid[32] = 2
    invalid[35] = 9
    var minimum = List[UInt8](length=42, fill=0)
    _set_weight(minimum, UInt16(1))
    minimum[32] = 2
    minimum[35] = 9
    var typical = List[UInt8](length=42, fill=0)
    _set_weight(typical, UInt16(400))
    typical[32] = 2
    typical[35] = 8
    var maximum = List[UInt8](length=42, fill=0)
    _set_weight(maximum, UInt16(1000))
    maximum[32] = 2
    maximum[35] = 9
    return [
        Os2MetadataCase(short^, Optional[UInt16](), False),
        Os2MetadataCase(invalid^, Optional[UInt16](), True),
        Os2MetadataCase(minimum^, Optional[UInt16](100), True),
        Os2MetadataCase(typical^, Optional[UInt16](400), False),
        Os2MetadataCase(maximum^, Optional[UInt16](900), True),
    ]
