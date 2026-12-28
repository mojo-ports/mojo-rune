# Rust-backed cases from system_fonts/android/xml.rs parse_familyset `<axis tag="wght">` policy.

def android_wght_axis_cases() -> List[Tuple[String, String, Optional[UInt16]]]:
    return [
        ("wght", "400", Optional[UInt16](UInt16(400))),
        (" WGHT ", "700.4", Optional[UInt16](UInt16(700))),
        ("wght", "700.5", Optional[UInt16](UInt16(701))),
        ("wght", "99.5", Optional[UInt16](UInt16(100))),
        ("wght", "900.5", Optional[UInt16](UInt16(900))),
        ("wght", "-25", Optional[UInt16](UInt16(100))),
        ("wght", "1200", Optional[UInt16](UInt16(900))),
        ("wdth", "400", Optional[UInt16]()),
        ("wght", "NaN", Optional[UInt16]()),
        ("wght", "inf", Optional[UInt16]()),
        ("wght", "bad", Optional[UInt16]()),
    ]
