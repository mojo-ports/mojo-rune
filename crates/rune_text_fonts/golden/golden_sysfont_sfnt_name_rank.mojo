# Rust-backed record-ranking rows from installed/sfnt.rs::parse_sfnt_family_name.

def sfnt_name_rank_cases() -> List[Tuple[UInt16, UInt16, UInt16, UInt16, Optional[UInt8]]]:
    return [
        (UInt16(3), UInt16(1), UInt16(0x0409), UInt16(16), Optional[UInt8](0)),
        (UInt16(3), UInt16(10), UInt16(0x0409), UInt16(16), Optional[UInt8](0)),
        (UInt16(3), UInt16(1), UInt16(0x0411), UInt16(16), Optional[UInt8](1)),
        (UInt16(0), UInt16(4), UInt16(0), UInt16(16), Optional[UInt8](1)),
        (UInt16(1), UInt16(0), UInt16(0), UInt16(16), Optional[UInt8](2)),
        (UInt16(1), UInt16(0), UInt16(0x0409), UInt16(16), Optional[UInt8](3)),
        (UInt16(3), UInt16(1), UInt16(0x0409), UInt16(1), Optional[UInt8](4)),
        (UInt16(3), UInt16(1), UInt16(0x0411), UInt16(1), Optional[UInt8](5)),
        (UInt16(0), UInt16(4), UInt16(0), UInt16(1), Optional[UInt8](5)),
        (UInt16(1), UInt16(0), UInt16(0), UInt16(1), Optional[UInt8](6)),
        (UInt16(1), UInt16(0), UInt16(1), UInt16(1), Optional[UInt8](7)),
        (UInt16(3), UInt16(0), UInt16(0x0409), UInt16(16), Optional[UInt8]()),
        (UInt16(1), UInt16(1), UInt16(0), UInt16(16), Optional[UInt8]()),
        (UInt16(3), UInt16(1), UInt16(0x0409), UInt16(4), Optional[UInt8]()),
    ]
