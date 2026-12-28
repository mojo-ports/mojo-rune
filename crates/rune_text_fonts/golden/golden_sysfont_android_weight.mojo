# Rust-backed cases from system_fonts/android.rs::parse_weight.

def android_weight_cases() -> List[Tuple[String, Optional[UInt16]]]:
    return [
        ("100", Optional[UInt16](UInt16(100))),
        ("400", Optional[UInt16](UInt16(400))),
        ("900", Optional[UInt16](UInt16(900))),
        (" 1 ", Optional[UInt16](UInt16(100))),
        ("999", Optional[UInt16](UInt16(900))),
        ("1000", Optional[UInt16](UInt16(900))),
        ("0", Optional[UInt16]()),
        ("1001", Optional[UInt16]()),
        ("-1", Optional[UInt16]()),
        ("+400", Optional[UInt16](UInt16(400))),
        ("400.0", Optional[UInt16]()),
        ("bold", Optional[UInt16]()),
        ("", Optional[UInt16]()),
        ("65536", Optional[UInt16]()),
    ]
