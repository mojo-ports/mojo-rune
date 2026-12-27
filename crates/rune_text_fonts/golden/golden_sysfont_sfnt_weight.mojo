# Rust-backed boundary cases from installed/sfnt.rs::reader_sfnt_meta.

def sfnt_weight_cases() -> List[Tuple[UInt16, Optional[UInt16]]]:
    return [
        (UInt16(0), Optional[UInt16]()),
        (UInt16(1), Optional[UInt16](100)),
        (UInt16(99), Optional[UInt16](100)),
        (UInt16(100), Optional[UInt16](100)),
        (UInt16(400), Optional[UInt16](400)),
        (UInt16(900), Optional[UInt16](900)),
        (UInt16(901), Optional[UInt16](900)),
        (UInt16(1000), Optional[UInt16](900)),
        (UInt16(1001), Optional[UInt16]()),
        (UInt16(65535), Optional[UInt16]()),
    ]
